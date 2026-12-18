"""Damages the store on a disk's image for the storage domain to find, and checks the image after the boot.

Usage:
    python3 -I Tests/Boot/damage-store.py damage <image> <lines>
    python3 -I Tests/Boot/damage-store.py check <image before the damage> <image> <lines> <serial log>

`damage` changes one bit in one copy of everything the store has twice, the first of one thing and the second of the
next, and in the only copy of one piece of a large value. It writes to <lines> what the inspector of
`make test-storage-recovery` has to say of that (`Tests/Guest/Domains/Inspector/Inspector.swift`).

`check` requires those lines in the log; every object that
was damaged in one copy to be as it was, in both; the piece to be as the damage left it; and, with that piece put back
in memory, the whole store to be what `Tools/read-store.py` reads, with every revision it had before.

Both print "DAMAGE: ..." and exit 0, or 1 with what differs.
"""

import io
import os
import runpy
import subprocess
import sys

TOOLS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Tools")
SYSTEM_NAME = subprocess.check_output(["sh", os.path.join(TOOLS, "system-name.sh")], text=True).strip()
READER = runpy.run_path(os.path.join(TOOLS, "read-store.py"))
BLOCK = READER["BLOCK"]
FIRST_BLOCK = READER["FIRST_BLOCK"]

# The start of the inspector's lines.
LINE_START = f"{SYSTEM_NAME}: domain inspector: "

# The lines of one report that the damage decides.
REPORT_LINE_COUNT = 2

# The start of the lines in which `Tools/read-store.py` says what an entry is, and what is in those for a revision.
# The others are of the state before the last commit, which the author's commits take the place of.
ENTRY_START = "  "
REVISION_MARK = ", made in "

# The bit that is changed.
BIT = 0x10


class Pairs(READER["Store"]):
    """A store whose reading notes what it has twice."""

    def __init__(self, file):
        self.pairs = {}
        super().__init__(file, FIRST_BLOCK, file.seek(0, os.SEEK_END) // BLOCK - FIRST_BLOCK)
        self.lines = self.walk()

    def read_twice(self, primary, mirror, what):
        """The bytes both blocks hold."""
        self.pairs[primary] = (mirror, what)
        return super().read_twice(primary, mirror, what)

    def damaged_blocks(self):
        """One copy of everything that either publication leads to: those of the superblocks, which opening the
        store writes again, those of the maps, and those of the rest."""
        unused = {slot for slot in range(READER["SLOTS"])
                  if slot not in [one.generation % READER["SLOTS"] for one in (self.current, self.before)]}
        found = {"a superblock": [], "a map": [], "the rest": []}

        for index, (primary, (mirror, what)) in enumerate(sorted(self.pairs.items())):
            if primary not in unused:
                found.get(what, found["the rest"]).append(mirror if index % 2 else primary)

        return found["a superblock"], found["a map"], found["the rest"]

    def lost_block(self):
        """The first block of a piece of a large value."""
        return min(min(blocks) for stored, blocks in self.objects.values() if stored.schema == "store.chunk")


def change(file, block):
    """Changes a bit of `block` of the store."""
    offset = (FIRST_BLOCK + block) * BLOCK + block * 37 % BLOCK
    file.seek(offset)
    byte = file.read(1)
    file.seek(offset)
    file.write(bytes([byte[0] ^ BIT]))


def damage(path, lines_path):
    """Damages the store of the image `path`."""
    with open(path, "r+b") as file:
        store = Pairs(file)
        superblocks, maps, others = store.damaged_blocks()
        lost = store.lost_block()

        for block in superblocks + maps + others + [lost]:
            change(file, block)

    count = len(maps) + len(others)

    with open(lines_path, "w", encoding="utf-8") as file:
        # Alone, and then beside the author, whose storage domain has nothing left to write again.
        for bad in (count, 0):
            file.write(f"{LINE_START}bad copies: {bad}, and {bad} are whole again\n")
            file.write(f"{LINE_START}lost objects: 1, the first at block {lost}\n")

    print(f"DAMAGE: {path}: one copy of {len(superblocks)} superblocks, {len(maps)} maps and {len(others)} others, "
          f"and the piece at block {lost}")
    return 0


def fail(reason):
    """Says `reason`, and returns the exit status."""
    print(f"DAMAGE: {reason}")
    return 1


def check(before_path, path, lines_path, log_path):
    """Checks the image `path` after the boot."""
    with open(before_path, "rb") as file:
        before = file.read()

    with open(path, "rb") as file:
        after = bytearray(file.read())

    with open(lines_path, encoding="utf-8") as file:
        expected = file.read().splitlines()

    with open(log_path, encoding="utf-8", errors="replace") as file:
        said = [line.rstrip("\r\n") for line in file
                if line.startswith((LINE_START + "bad copies", LINE_START + "lost objects"))]

    # Beside the author the storage domain's first life faults: the inspector may have had its report by then, and
    # gets the same from the next.
    first, later = expected[:REPORT_LINE_COUNT], expected[REPORT_LINE_COUNT:]
    later_count = len(said) // REPORT_LINE_COUNT - 1

    if later_count < 1 or said != first + later * later_count:
        return fail(f"{log_path}: the inspector said {said}, not {expected}")

    original = Pairs(io.BytesIO(before))
    _, _, others = original.damaged_blocks()
    lost = original.lost_block()

    def place(block):
        return slice((FIRST_BLOCK + block) * BLOCK, (FIRST_BLOCK + block + 1) * BLOCK)

    for block in others:
        if after[place(block)] != before[place(block)]:
            return fail(f"{path}: the copy in block {block} is not as it was before the damage")

    if bytes(a ^ b for a, b in zip(after[place(lost)], before[place(lost)])).count(0) != BLOCK - 1:
        return fail(f"{path}: the lost piece at block {lost} was written over")

    after[place(lost)] = before[place(lost)]

    try:
        mended = Pairs(io.BytesIO(bytes(after)))
    except READER["StoreError"] as error:
        return fail(f"{path}: {error}")

    missing = [line for line in original.lines
               if (line.startswith(ENTRY_START) or REVISION_MARK in line) and line not in mended.lines]

    if missing:
        return fail(f"{path}: the store does not hold any more: {missing[0]}")

    print(f"DAMAGE: {path}: {len(others)} copies are as they were, every other one is whole, and the lost piece "
          "was left alone")
    return 0


def main(arguments):
    """Does what the arguments say, and returns the exit status."""
    if len(arguments) == 3 and arguments[0] == "damage":
        return damage(*arguments[1:])

    if len(arguments) == 5 and arguments[0] == "check":
        return check(*arguments[1:])

    print("usage: damage-store.py damage <image> <lines> | check <image before> <image> <lines> <serial log>",
          file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
