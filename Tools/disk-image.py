"""Makes the disk image the boot gives the block device, and checks it after the boot.

Usage:
    python3 -I Tools/disk-image.py make <image>
    python3 -I Tools/disk-image.py keep <image>
    python3 -I Tools/disk-image.py blank <image>
    python3 -I Tools/disk-image.py check <image>

`make` writes a 4 MiB image afresh: the host's bytes in its first 64 KiB, zeros after. `keep`
does so only when there is no image of that size yet, so that a disk lives from run to run. `blank`
writes zeros alone, for a store that takes the whole disk. `check`
reads it after QEMU has exited and requires the scribe domain's bytes 512 KiB in, the host's
bytes still at the start, and zeros in the rest of the first mebibyte. The other three are the
storage domain's, whose store `Tools/read-store.py` checks. It prints "DISK: ..." and exits 0, or 1 with
what differs.

The bytes are those of `Domains/Scribe/Scribe.swift`, `hostByte(at:)` and `scribeByte(at:)`: the
same formulas, the same constants.
"""

import os
import sys

# The image's size: 8192 sectors of 512 bytes, as QEMU_MACHINE_FLAGS' null disk.
IMAGE_BYTE_COUNT = 4 * 1024 * 1024

# The part checked here: the rest is the store's (`StorageDemonstration.firstBlock`).
CHECKED_BYTE_COUNT = 1024 * 1024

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


def make(path):
    """Writes the image before the boot: the host's bytes, zeros after."""
    image = bytearray(IMAGE_BYTE_COUNT)
    image[0:BUFFER_BYTE_COUNT] = bytes(host_byte(offset) for offset in range(BUFFER_BYTE_COUNT))

    with open(path, "wb") as file:
        file.write(image)


def keep(path):
    """Makes the image unless there is one."""
    if not os.path.exists(path) or os.path.getsize(path) != IMAGE_BYTE_COUNT:
        make(path)


def blank(path):
    """Writes an image of zeros."""
    with open(path, "wb") as file:
        file.write(bytes(IMAGE_BYTE_COUNT))


def check(path):
    """Checks the image after the boot; returns the process's exit status."""
    with open(path, "rb") as file:
        image = file.read()

    if len(image) != IMAGE_BYTE_COUNT:
        print(f"DISK: {path} holds {len(image)} bytes, not {IMAGE_BYTE_COUNT}")
        return 1

    expected = expected_image()

    for offset in range(CHECKED_BYTE_COUNT):
        if image[offset] != expected[offset]:
            print(f"DISK: byte {offset} of {path} is {image[offset]:#04x}, not {expected[offset]:#04x}")
            return 1

    print(f"DISK: the host's {BUFFER_BYTE_COUNT // 1024} KiB kept, and the scribe's at "
          f"{WRITTEN_OFFSET // 1024} KiB as written")
    return 0


def main(arguments):
    if len(arguments) != 2 or arguments[0] not in ("make", "keep", "blank", "check"):
        print(__doc__.strip().splitlines()[2:7], file=sys.stderr)
        return 2

    command, path = arguments

    if command == "make":
        make(path)
        return 0

    if command == "keep":
        keep(path)
        return 0

    if command == "blank":
        blank(path)
        return 0

    return check(path)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
