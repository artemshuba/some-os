"""Makes the images of disks on which the storage domain may open no store, and checks that it wrote nothing
to one.

Usage:
    python3 -I Tests/Boot/unfit-disk.py make <kind> <store's image> <image>
    python3 -I Tests/Boot/unfit-disk.py check <image as made> <image> <QEMU's log>

`make` copies the store's image, which a boot left whole, and breaks the copy as <kind> says:

- `first-version`: both superblocks of the format's version 1, in place of the store;
- `later-version`: every superblock says a version this kernel does not know;
- `two-stores`: the two copies of the newest superblock are each whole, and differ;
- `grown`: the store is whole, and the disk is larger than the one it was made for;
- `torn-mark`: no store, and a mark of a new one with a wrong bit;
- `other-mark`: no store, and the whole mark of an extent of one block less.

`check` requires every byte after the first mebibyte, which is the scribe domain's, to be as it was made,
and the block device to have taken one write at most, the scribe's: one of the same bytes would not show
in the image. Prints "UNFIT DISK: ..." and exits 0, or 1 with what differs.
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

# A chain of the block device that writes the disk, in QEMU's trace: one descriptor it writes, two it reads.
WRITE_CHAIN = re.compile(r"^virtqueue_pop .*\bin_num 1 out_num 2\b")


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


def check(made, path, log):
    """Checks the image `path`, which was `made`; returns the process's exit status."""
    with open(made, "rb") as file:
        expected = file.read()

    with open(path, "rb") as file:
        found = file.read()

    if found[STORE_OFFSET:] != expected[STORE_OFFSET:] or len(found) != len(expected):
        print(f"UNFIT DISK: {path}: something was written after the first mebibyte")
        return 1

    with open(log, encoding="utf-8", errors="replace") as file:
        chains = [line for line in file if line.startswith("virtqueue_pop ")]

    # The block device's queue is the second that took a chain (`check-virtio.sh`).
    queues = list(dict.fromkeys(line.split()[2] for line in chains))
    writes = sum(1 for line in chains if line.split()[2] == queues[1] and WRITE_CHAIN.match(line))

    if writes > 1:
        print(f"UNFIT DISK: {path}: the block device took {writes} writes, not the scribe's alone")
        return 1

    print(f"UNFIT DISK: {path}: nothing was written after the first mebibyte")
    return 0


def main(arguments):
    """Does what the arguments say, and returns the exit status."""
    if len(arguments) == 4 and arguments[0] == "make" and arguments[1] in KINDS:
        make(*arguments[1:])
        return 0

    if len(arguments) == 4 and arguments[0] == "check":
        return check(*arguments[1:])

    print(f"usage: unfit-disk.py make {'|'.join(KINDS)} <store's image> <image> | "
          "check <image as made> <image> <QEMU's log>", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
