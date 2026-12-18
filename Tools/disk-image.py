"""Makes the disk images the boot gives the block device, and checks one after the boot.

Usage:
    python3 -I Tools/disk-image.py make <image> [<size>]
    python3 -I Tools/disk-image.py keep <image> [<size>]
    python3 -I Tools/disk-image.py whole <image> [<size>]
    python3 -I Tools/disk-image.py check <image>

`make` makes the image afresh: the host's bytes in its first 64 KiB, and after its first mebibyte, the
scribe domain's, the mark of a new extent, in which the storage domain may then make a store. The rest
is zeros, and a hole in the file: an image of 1 TiB takes a few blocks of the host's disk. A size is a
number of bytes, or of as many KiB, MiB, GiB or TiB with a K, M, G or T after it; 1G when none is given.

`keep` does so only when there is no image yet, so that a disk lives from run to run. It never writes to
one that is there: when a size is given and the image has another, it says so and exits 1.

`whole` makes an image whose store takes the whole disk: the mark alone, in its first block.

`check` reads the image after QEMU has exited and requires the scribe domain's bytes 512 KiB in, the
host's bytes still at the start, and zeros in the rest of the first mebibyte. What follows is the
storage domain's, which `Tools/read-store.py` reads. It prints "DISK: ..." and exits 0, or 1 with what
differs.

The bytes are those of `Tests/Guest/Domains/Scribe/Scribe.swift`, `hostByte(at:)` and `scribeByte(at:)`: the same
formulas, the same constants. The mark is `FreshMark` of `Libraries/StoreFormat`, written here again.
"""

import hashlib
import os
import struct
import sys
import tempfile

# The size of a new image when none is asked for.
DEFAULT_BYTE_COUNT = 1 << 30

# What a letter after a size multiplies it by.
SIZE_UNITS = {"K": 1 << 10, "M": 1 << 20, "G": 1 << 30, "T": 1 << 40}

# The part that is checked here, the scribe's: the store starts after it
# (`StorageDemonstration.firstBlock`).
CHECKED_BYTE_COUNT = 1024 * 1024

# The bytes of a block of the store's.
BLOCK_BYTE_COUNT = 4096

# The mark of a new extent: its magic, the version of the store's format, the bytes of a block, the
# extent's first block on the disk and its blocks; then the SHA-256 of all that.
MARK = struct.Struct("<8sIIQQ")
MARK_MAGIC = b"SWOSNEW2"
FORMAT_VERSION = 2

# The bytes of one sector (virtio 1.3, 5.2.6).
SECTOR_BYTE_COUNT = 512

# The bytes of the scribe's buffer: what the host writes at the start, and the scribe writes back.
BUFFER_BYTE_COUNT = 64 * 1024

# Where the scribe writes: sector 1024, `Scribe.writtenSector`.
WRITTEN_OFFSET = 1024 * SECTOR_BYTE_COUNT

# `Scribe.hostStride`, `Scribe.scribeStride` and `Scribe.scribeBias`.
HOST_STRIDE = 7
SCRIBE_STRIDE = 13
SCRIBE_BIAS = 0x5A

# A byte's values.
BYTE_MASK = 0xFF


def host_byte(offset):
    """The byte the host writes `offset` bytes into the disk."""
    return (offset * HOST_STRIDE + offset // SECTOR_BYTE_COUNT) & BYTE_MASK


def scribe_byte(offset):
    """The byte the scribe writes `offset` bytes into its buffer."""
    return (offset * SCRIBE_STRIDE + offset // SECTOR_BYTE_COUNT + SCRIBE_BIAS) & BYTE_MASK


def expected_image():
    """The checked part of the image as it must be after the boot."""
    image = bytearray(CHECKED_BYTE_COUNT)
    image[0:BUFFER_BYTE_COUNT] = bytes(host_byte(offset) for offset in range(BUFFER_BYTE_COUNT))
    image[WRITTEN_OFFSET:WRITTEN_OFFSET + BUFFER_BYTE_COUNT] = bytes(
        scribe_byte(offset) for offset in range(BUFFER_BYTE_COUNT))
    return image


def byte_count(text):
    """The bytes that `text`, a size such as 4M, says."""
    unit = SIZE_UNITS.get(text[-1:].upper(), 1)
    digits = text[:-1] if unit > 1 else text

    if not digits.isdecimal() or int(digits) == 0 or int(digits) * unit % BLOCK_BYTE_COUNT:
        sys.exit(f"DISK: {text} is no size: say a number of bytes, whole blocks of 4K, or one like 4M, 1G or 1T")

    return int(digits) * unit


def mark(first_block, block_count):
    """The first block of a new extent of `block_count` blocks from `first_block` on."""
    fields = MARK.pack(MARK_MAGIC, FORMAT_VERSION, BLOCK_BYTE_COUNT, first_block, block_count)
    return (fields + hashlib.sha256(fields).digest()).ljust(BLOCK_BYTE_COUNT, b"\0")


def write_image(path, size, pieces, *, replace=True):
    """Makes the image of `size` bytes that holds `pieces`, each at its offset, and zeros elsewhere.

    It takes its name only once it is whole: whoever finds an image finds all of it."""
    with tempfile.TemporaryDirectory(dir=os.path.dirname(path) or ".") as directory:
        unfinished = os.path.join(directory, "disk.img")

        with open(unfinished, "wb") as file:
            for offset, piece in pieces:
                file.seek(offset)
                file.write(piece)

            file.truncate(size)

        if replace:
            os.replace(unfinished, path)
        else:
            # Only one creator can give its completed image this name. The caller checks the
            # winning image's size even if another launch got there first.
            try:
                os.link(unfinished, path)
            except FileExistsError:
                pass


def make(path, size, *, replace=True):
    """Makes the image before the boot: the host's bytes, and the mark of a new store's extent."""
    if size <= CHECKED_BYTE_COUNT:
        sys.exit("DISK: an image has more than 1 MiB: the first is the scribe domain's")

    first_block = CHECKED_BYTE_COUNT // BLOCK_BYTE_COUNT
    write_image(path, size, [
        (0, bytes(host_byte(offset) for offset in range(BUFFER_BYTE_COUNT))),
        (CHECKED_BYTE_COUNT, mark(first_block, size // BLOCK_BYTE_COUNT - first_block)),
    ], replace=replace)


def keep(path, size):
    """Makes the image unless there is one; returns the process's exit status."""
    if not os.path.exists(path):
        make(path, size or DEFAULT_BYTE_COUNT, replace=False)

    found = os.path.getsize(path)

    if size not in (None, found):
        print(f"DISK: {path} has {found} bytes, not the {size} asked for, and is left as it is: "
              "`make run-fresh` replaces it with a new disk, and what is on it is lost")
        return 1

    return 0


def whole(path, size):
    """Makes an image that is one new extent."""
    write_image(path, size, [(0, mark(0, size // BLOCK_BYTE_COUNT))])


def check(path):
    """Checks the image after the boot; returns the process's exit status."""
    with open(path, "rb") as file:
        image = file.read(CHECKED_BYTE_COUNT)

    expected = expected_image()

    if len(image) != len(expected):
        print(f"DISK: {path} holds {len(image)} bytes")
        return 1

    for offset in range(CHECKED_BYTE_COUNT):
        if image[offset] != expected[offset]:
            print(f"DISK: byte {offset} of {path} is {image[offset]:#04x}, not {expected[offset]:#04x}")
            return 1

    print(f"DISK: the host's {BUFFER_BYTE_COUNT // 1024} KiB kept, and the scribe's at "
          f"{WRITTEN_OFFSET // 1024} KiB as written")
    return 0


def main(arguments):
    command = arguments[0] if arguments else None

    if command == "check" and len(arguments) == 2:
        return check(arguments[1])

    if command not in ("make", "keep", "whole") or len(arguments) not in (2, 3):
        print("usage: disk-image.py make|keep|whole <image> [<size>] | check <image>", file=sys.stderr)
        return 2

    path = arguments[1]
    size = byte_count(arguments[2]) if len(arguments) == 3 else None

    if command == "keep":
        return keep(path, size)

    (make if command == "make" else whole)(path, size or DEFAULT_BYTE_COUNT)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
