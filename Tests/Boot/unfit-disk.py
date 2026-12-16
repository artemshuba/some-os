"""Makes the images of disks on which the storage domain may open no store, and checks that it wrote nothing
to one.

Usage:
    python3 -I Tests/Boot/unfit-disk.py make <kind> <store's image> <image>
    python3 -I Tests/Boot/unfit-disk.py check <image as made> <image> <QEMU's log>
    python3 -I Tests/Boot/unfit-disk.py trace <QEMU's log>

`make` copies the store's image, which a boot left whole, and breaks the copy as <kind> says:

- `first-version`: both superblocks of the format's version 1, in place of the store;
- `later-version`: every superblock says a version this kernel does not know;
- `two-stores`: the two copies of the newest superblock are each whole, and differ;
- `grown`: the store is whole, and the disk is larger than the one it was made for;
- `torn-mark`: no store, and a mark of a new one with a wrong bit;
- `other-mark`: no store, and the whole mark of an extent of one block less.

`check` compares the entire image. Both `check` and `trace` require one active block queue
with the driver's initial read and no writes, even ones that leave the same bytes on disk.
The null device has no backing file, so it uses `trace` alone.
"""

import hashlib
import os
import re
import runpy
import shutil
import struct
import sys

TOOLS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Tools")
READER = runpy.run_path(os.path.join(TOOLS, "read-store.py"))
DISK = runpy.run_path(os.path.join(TOOLS, "disk-image.py"))
BLOCK = READER["BLOCK"]
FIRST_BLOCK = READER["FIRST_BLOCK"]
STORE_OFFSET = FIRST_BLOCK * BLOCK

# Where a superblock has its format's version, its first checksum, and the free blocks at the last sweep.
VERSION_OFFSET = 8
FIRST_SUM_OFFSET = READER["FIRST_CHECKED"]
SWEPT_OFFSET = 120
LAST_SUM_OFFSET = READER["LAST_CHECKED"]

# A superblock of version 1: the magic, the version, zero, the generation, the store's blocks, its tail and
# its root; then the SHA-256 of all that.
FIRST_VERSION = struct.Struct("<8sIIQII32s")

# QEMU 11.1.4 virtqueue_pop. The only active queue belongs to the disk in this profile.
# A read has two device-writable buffers (data and status) and one header. A flush
# has only status and header. A write supplies its data in a second outgoing buffer.
CHAIN = re.compile(r"virtqueue_pop vq (\S+) elem \S+ in_num (\d+) out_num (\d+)")
READ = ("2", "1")
FLUSH = ("1", "1")


def first_version(file, blocks):
    """Puts a store of version 1 in place of the one of `blocks` blocks."""
    file.write(bytes(blocks * BLOCK))

    for slot in range(2):
        fields = FIRST_VERSION.pack(b"SWOSSTO1", 1, 0, 2 + slot, blocks, 9, bytes(32))
        file.seek(STORE_OFFSET + slot * BLOCK)
        file.write(fields + hashlib.sha256(fields).digest())


def change(file, block, offset, value, sum_offset):
    """Puts `value` at `offset` of the superblock `block`, and the checksum of what is before
    `sum_offset` there."""
    file.seek(STORE_OFFSET + block * BLOCK)
    data = bytearray(file.read(BLOCK))
    data[offset:offset + len(value)] = value
    data[sum_offset:sum_offset + 32] = hashlib.sha256(data[:sum_offset]).digest()
    file.seek(STORE_OFFSET + block * BLOCK)
    file.write(data)


def later_version(file, blocks):
    """Has every superblock of the store of `blocks` blocks say a version after this one's."""
    for slot in range(READER["SLOTS"]):
        for block in (slot, blocks - 1 - slot):
            change(file, block, VERSION_OFFSET, struct.pack("<I", 3), FIRST_SUM_OFFSET)


def two_stores(file, blocks):
    """Has the second copy of the newest superblock of the store of `blocks` blocks say something else."""
    newest = READER["Store"](file, FIRST_BLOCK, blocks).current
    block = blocks - 1 - newest.generation % READER["SLOTS"]
    change(file, block, SWEPT_OFFSET, struct.pack("<Q", newest.swept - 1), LAST_SUM_OFFSET)


def grown(file, _):
    """Gives the disk a mebibyte more."""
    file.truncate(os.fstat(file.fileno()).st_size + STORE_OFFSET)


def torn_mark(file, blocks):
    """Puts a mark with a wrong bit in place of the store of `blocks` blocks."""
    mark = bytearray(DISK["mark"](FIRST_BLOCK, blocks))
    mark[DISK["MARK"].size] ^= 0x10
    file.write(bytes(mark).ljust(blocks * BLOCK, b"\0"))


def other_mark(file, blocks):
    """Puts the mark of one block less in place of the store of `blocks` blocks."""
    file.write(DISK["mark"](FIRST_BLOCK, blocks - 1).ljust(blocks * BLOCK, b"\0"))


KINDS = {"first-version": first_version, "later-version": later_version, "two-stores": two_stores,
         "grown": grown, "torn-mark": torn_mark, "other-mark": other_mark}


def make(kind, store, path):
    """Makes the image `path` of a disk as `kind` says from the image `store`."""
    shutil.copyfile(store, path)

    with open(path, "r+b") as file:
        file.seek(STORE_OFFSET)
        KINDS[kind](file, READER["blocks_after"](FIRST_BLOCK, file))


def check_trace(log):
    """Reject missing evidence, unexpected queues, writes and unknown request shapes."""
    queue = None
    with open(log, encoding="utf-8", errors="replace") as file:
        for line in file:
            if not line.startswith("virtqueue_pop"):
                continue
            match = CHAIN.fullmatch(line.rstrip())
            if not match:
                raise ValueError("malformed virtqueue_pop record")
            current, incoming, outgoing = match.groups()
            shape = (incoming, outgoing)
            if queue is None:
                if shape != READ:
                    raise ValueError("the disk must probe its status with a read")
                queue = current
            if queue != current:
                raise ValueError("more than one active queue in the storage profile")
            if shape not in (READ, FLUSH):
                raise ValueError(f"write or unexpected request: {line.strip()}")
    if queue is None:
        raise ValueError("missing disk trace")


def check(made, path, log):
    """The storage-only profile makes no changes, even before the store's first block."""
    with open(made, "rb") as original, open(path, "rb") as after:
        if original.read() != after.read():
            raise ValueError("disk contents changed")
    check_trace(log)


def main(arguments):
    """Does what the arguments say, and returns the exit status."""
    if len(arguments) == 4 and arguments[0] == "make" and arguments[1] in KINDS:
        make(*arguments[1:])
        return 0

    try:
        if len(arguments) == 4 and arguments[0] == "check":
            check(*arguments[1:])
            print(f"UNFIT DISK: {arguments[2]}: unchanged, no writes")
            return 0
        if len(arguments) == 2 and arguments[0] == "trace":
            check_trace(arguments[1])
            print("UNFIT DISK: no writes")
            return 0
    except ValueError as error:
        print(f"UNFIT DISK: {error}")
        return 1

    print(f"usage: unfit-disk.py make {'|'.join(KINDS)} <store's image> <image> | "
          "check <image as made> <image> <QEMU's log> | trace <QEMU's log>", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
