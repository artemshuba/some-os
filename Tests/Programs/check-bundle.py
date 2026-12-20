"""Checks the programs a linked kernel carries against its program profile, apart from the build's own lists.

Usage: check-bundle.py <profile> <build folder>

Reads the bundle's object, `objects/Kernel/Arch/aarch64/Box/bundle.o`, and the kernel, `kernel.elf`, in the
build folder. The object's table must hold one row per program the profile carries, in the order of their
IDs, which EXPECTED lists here by hand rather than reading the inventory. In the kernel each row's ID, address
and byte count must name the bytes between its program's two labels, the same bytes as the program's stripped
image in `programs/bundled`. A profile with no program has no row in the object and no program in the kernel,
whether or not the linker kept the empty table. Prints one line with the profile and the programs it found.
"""
import pathlib
import struct
import sys

# The programs by ID: the raw values of `BundledProgram`'s cases, each written beside its name so that a
# removed program leaves a gap rather than moving the others, and the IDs each profile carries.
NAMES = {
    0: "first", 1: "intruder", 2: "hijacker", 3: "stackrunner", 4: "undefined", 5: "sandbox", 6: "spinner",
    7: "twin", 8: "hello", 9: "grower", 10: "writablecode", 11: "recycler", 12: "primes", 13: "fpstate",
    14: "heapedge", 15: "flooder", 16: "version", 17: "printer", 18: "longline", 19: "statistics",
    20: "objects", 21: "copies", 22: "exhaustion", 23: "doublefree", 24: "identity",
    25: "greet", 26: "arguments", 27: "vector", 28: "reader", 29: "taker", 30: "pipeend",
    31: "count",
}
EXPECTED = {
    "direct": tuple(range(0, 16)),
    "product": (16, 25, 31),
    "efi-test": (8, 16, 25, 31),
    "swift-apps": tuple(range(0, 32)),
    "empty": (),
}

# A row of the table (Kernel/Arch/aarch64/include/BundleTable.h): ID, address and byte count.
ROW = struct.Struct("<QQQ")

# The table's section in the bundle's object, its labels and the labels around each program in the kernel.
TABLE_SECTION = ".rodata.bundle_table"
TABLE_START, TABLE_END = "bundle_table", "bundle_table_end"
PROGRAM_LABEL = "arch_program_"
PROGRAM_END = "_end"

BUNDLE_OBJECT = "objects/Kernel/Arch/aarch64/Box/bundle.o"
SECTION_SYMBOLS = 2
SECTION_NO_BITS = 8


class Refused(Exception):
    """What is wrong with the kernel's bundle."""


def require(condition, problem):
    if not condition:
        raise Refused(problem)


def read_sections(data):
    """The sections of a 64-bit little-endian ELF file, with their names, and its symbols by name."""
    require(data[:6] == b"\x7fELF\x02\x01", "not a 64-bit little-endian ELF file")
    sections_at, = struct.unpack_from("<Q", data, 40)
    section_size, section_count, names_index = struct.unpack_from("<HHH", data, 58)
    raw = [struct.unpack_from("<IIQQQQIIQQ", data, sections_at + index * section_size)
           for index in range(section_count)]
    names_at = raw[names_index][4]
    sections = [(data[names_at + name:data.index(b"\0", names_at + name)].decode(), kind, address, offset, size)
                for name, kind, _, address, offset, size, _, _, _, _ in raw]
    symbols = {}

    for _, kind, _, _, offset, size, link, _, _, entry_size in raw:
        if kind != SECTION_SYMBOLS:
            continue

        strings = raw[link][4]

        # The first symbol is the format's empty one.
        for at in range(offset + entry_size, offset + size, entry_size):
            name_at, _, _, section, address, _ = struct.unpack_from("<IBBHQQ", data, at)
            name = data[strings + name_at:data.index(b"\0", strings + name_at)].decode()

            if section != 0:
                symbols[name] = address

    return sections, symbols


def object_ids(data):
    """The IDs in the rows of the bundle's object: its first word, which needs no relocation."""
    sections, _ = read_sections(data)
    tables = [(offset, size) for name, _, _, offset, size in sections if name == TABLE_SECTION]
    require(len(tables) == 1, f"the bundle's object has {len(tables)} {TABLE_SECTION} sections, not one")
    offset, size = tables[0]
    require(size % ROW.size == 0, f"the object's table is {size} bytes, not whole rows")
    return tuple(ROW.unpack_from(data, offset + at)[0] for at in range(0, size, ROW.size))


def read_at(data, sections, address, size):
    """The `size` bytes the kernel's file holds at `address`."""
    for _, kind, start, offset, length in sections:
        if kind != SECTION_NO_BITS and start <= address and address + size <= start + length:
            return data[offset + address - start:offset + address - start + size]

    raise Refused(f"no section holds {size} bytes at {address:#x}")


def kernel_rows(data):
    """The rows of the kernel's table, and the programs between labels in the kernel."""
    sections, symbols = read_sections(data)
    programs = sorted(name[len(PROGRAM_LABEL):] for name in symbols
                      if name.startswith(PROGRAM_LABEL) and not name.endswith(PROGRAM_END))

    if TABLE_START not in symbols:
        return (), programs, symbols, sections

    start, end = symbols[TABLE_START], symbols[TABLE_END]
    require((end - start) % ROW.size == 0, f"the kernel's table is {end - start} bytes, not whole rows")
    table = read_at(data, sections, start, end - start)
    return tuple(ROW.iter_unpack(table)), programs, symbols, sections


def check(profile, folder):
    """Refuses a kernel whose bundle is not its profile's; returns the names of its programs."""
    expected = EXPECTED[profile]
    require(object_ids((folder / BUNDLE_OBJECT).read_bytes()) == expected,
            f"the bundle's object does not hold the rows of IDs {list(expected)}")
    data = (folder / "kernel.elf").read_bytes()
    rows, programs, symbols, sections = kernel_rows(data)
    require(tuple(row[0] for row in rows) == expected, f"the kernel's table has IDs {[row[0] for row in rows]}")
    require(programs == sorted(NAMES[id] for id in expected), f"the kernel carries {programs}")

    for id, address, size in rows:
        name = NAMES[id]
        label = PROGRAM_LABEL + name
        require(symbols.get(label) == address, f"row {id} does not point at {label}")
        require(symbols.get(label + PROGRAM_END) == address + size, f"row {id} does not end at {name}'s end")
        image = (folder / "programs/bundled" / f"{name}.elf").read_bytes()
        require(read_at(data, sections, address, size) == image, f"{name}'s bytes are not its stripped image")

    return [NAMES[id] for id in expected]


def main():
    profile, folder = sys.argv[1], pathlib.Path(sys.argv[2])

    try:
        names = check(profile, folder)
    except (Refused, OSError, KeyError) as problem:
        print(f"BUNDLE: FAIL {profile} in {folder}: {problem}")
        return 1

    print(f"BUNDLE: {profile} in {folder}: {len(names)} programs: {' '.join(names) or 'none'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
