"""Checks the linked images of the Swift programs: how they start, what they need and how they load.

Usage: check-swift-programs.py <program.elf>...

Each must be a static AArch64 executable that starts at its one `_start`, has one `main` and one
`putchar`, and nothing left undefined. A program of ALLOCATING has one allocator, and one of
WITHOUT_HEAP has nothing of it; every image must be of one of the two, and every name of theirs have
its image. Only the programs of PROCESS_INFO carry the code of `ProcessInfo`, though every one is
compiled with it; the others may keep its class metadata, which Swift 6.4.3 puts in the one data
section of the program's module. Its segments must start on pages of their own, never be both writable and executable, and
hold the output buffer in writable memory. Prints one line per image with its segments and the pages
they take, or what is wrong with it.
"""
import collections
import pathlib
import re
import struct
import sys

PAGE = 4096
MACHINE_AARCH64 = 183
TYPE_EXECUTABLE = 2
SEGMENT_LOAD = 1
SECTION_SYMBOLS = 2
EXECUTE, WRITE, READ = 1, 2, 4

# Every program has exactly one of each: the kernel's entry, the compiler's and the one `print` calls.
SINGLE_SYMBOLS = ("_start", "main", "putchar")

# The runtime's output with its buffer (Runtime/Swift/output.swift), which needs zeroed writable memory. Swift
# puts a hash of the file's name in the middle of a private variable's.
BUFFER_SYMBOL = re.compile(r"\$[se]\d+ApplicationOutput6output33_[0-9A-F]{32}LLAA07ProgramB0Vvp")

# What the compiler adds to a global variable it initializes on its first use. The output must have none of
# it: every printed byte would go through it.
LAZY_OUTPUT = re.compile(r"\$[se]\d+ApplicationOutput.*_W[zZ]")

# The programs that allocate, and those that must not carry a heap they never use.
ALLOCATING = {
    "statistics", "objects", "copies", "exhaustion", "doublefree", "version", "identity", "greet", "arguments",
    "reader", "count",
}
WITHOUT_HEAP = {"printer", "longline"}

# The programs that use `ProcessInfo` (Runtime/Swift/ProcessInfo.swift), and what is in the name
# of each of its symbols.
PROCESS_INFO = {"version", "identity"}
PROCESS_INFO_NAME = "ProcessInfo"

# The ends of the names of the class metadata of `ProcessInfo` and of the deinitializers it points to. The
# compiler sets no data sections (lib/IRGen/IRGen.cpp passes only FunctionSections to LLVM), so the
# linker keeps the metadata of every class of the module once any class of it is used.
CLASS_METADATA_ENDINGS = ("CMf", "CN", "CfD", "Cfd")

# What the program's heap (Runtime/Swift/heap.swift) defines, and what else in a program
# without one would mean that it allocates.
HEAP_SYMBOLS = ("posix_memalign", "free")
ALLOCATION_SYMBOLS = (*HEAP_SYMBOLS, "swift_slowAlloc", "swift_allocObject", "swift_slowDealloc")

Segment = collections.namedtuple("Segment", "flags address file_size memory_size")
Symbol = collections.namedtuple("Symbol", "name section address size")


class Refused(Exception):
    """What is wrong with an image."""


def require(condition, problem):
    if not condition:
        raise Refused(problem)


def read_image(data):
    """The entry, loadable segments and symbols of a 64-bit little-endian ELF file."""
    require(data[:6] == b"\x7fELF\x02\x01", "not a 64-bit little-endian ELF file")
    (kind, machine, _, entry, segments_at, sections_at, _, _, segment_size, segment_count,
     section_size, section_count, _) = struct.unpack_from("<HHIQQQIHHHHHH", data, 16)
    require((kind, machine) == (TYPE_EXECUTABLE, MACHINE_AARCH64), "not a static AArch64 executable")
    segments, symbols = [], []

    for index in range(segment_count):
        kind, flags, _, address, _, file_size, memory_size, _ = struct.unpack_from(
            "<IIQQQQQQ", data, segments_at + index * segment_size)

        if kind == SEGMENT_LOAD:
            segments.append(Segment(flags, address, file_size, memory_size))

    sections = [struct.unpack_from("<IIQQQQIIQQ", data, sections_at + index * section_size)
                for index in range(section_count)]

    for _, kind, _, _, offset, size, link, _, _, entry_size in sections:
        if kind != SECTION_SYMBOLS:
            continue

        names = sections[link][4]

        # The first symbol is the format's empty one.
        for at in range(offset + entry_size, offset + size, entry_size):
            name_at, _, _, section, address, symbol_size = struct.unpack_from("<IBBHQQ", data, at)
            name = data[names + name_at:data.index(b"\0", names + name_at)].decode()
            symbols.append(Symbol(name, section, address, symbol_size))

    return entry, segments, symbols


def check(name, data):
    """Refuses a wrong image of the program `name`; returns its segments, and the bytes of the metadata of
    `ProcessInfo` it keeps without using it."""
    require(name in ALLOCATING | WITHOUT_HEAP, "is not said to allocate or not to")
    entry, segments, symbols = read_image(data)
    found = collections.defaultdict(list)

    for symbol in symbols:
        found[symbol.name].append(symbol)
        require(symbol.section != 0, f"{symbol.name} is undefined")

    heap = HEAP_SYMBOLS if name in ALLOCATING else ()

    for single in (*SINGLE_SYMBOLS, *heap):
        require(len(found[single]) == 1, f"has {len(found[single])} of {single}, not one")

    buffers = [symbol for symbol in symbols if BUFFER_SYMBOL.fullmatch(symbol.name)]
    require(len(buffers) == 1, f"has {len(buffers)} output buffers, not one")
    lazy = sorted(symbol for symbol in found if LAZY_OUTPUT.fullmatch(symbol))
    require(not lazy, f"initializes its output on first use: {', '.join(lazy)}")

    if name in WITHOUT_HEAP:
        for symbol in ALLOCATION_SYMBOLS:
            require(symbol not in found, f"reaches the allocator through {symbol}")

    carried = sorted(symbol for symbol in found if PROCESS_INFO_NAME in symbol)
    code = [symbol for symbol in carried if not symbol.endswith(CLASS_METADATA_ENDINGS)]

    if name in PROCESS_INFO:
        require(code, "lacks the code of ProcessInfo")
    else:
        require(not code, f"carries the code of ProcessInfo: {', '.join(code)}")
    require(entry == found["_start"][0].address, "does not start at _start")
    end = 0

    for segment in segments:
        require(segment.address % PAGE == 0, f"a segment starts off a page, at {segment.address:#x}")
        require(segment.address >= end, "two segments share a page")
        require(segment.flags & (WRITE | EXECUTE) != WRITE | EXECUTE, "a segment is writable and executable")
        end = segment.address + pages(segment) * PAGE

    buffer = buffers[0]
    holders = [segment for segment in segments
               if segment.address <= buffer.address
               and buffer.address + buffer.size <= segment.address + segment.memory_size]
    require(len(holders) == 1 and holders[0].flags & WRITE, "the output buffer is not in writable memory")
    return segments, sum(symbol.size for symbol in symbols
                         if name not in PROCESS_INFO and PROCESS_INFO_NAME in symbol.name)


def pages(segment):
    return -(-segment.memory_size // PAGE)


def describe(segment):
    flags = "".join(letter if segment.flags & bit else "-"
                    for letter, bit in (("r", READ), ("w", WRITE), ("x", EXECUTE)))
    return f"{flags} {segment.file_size}/{segment.memory_size}"


def main(paths):
    paths = [pathlib.Path(path) for path in paths]
    names = collections.Counter(path.stem for path in paths)
    wrong = [f"{name}: has {names[name]} images, not one"
             for name in sorted(ALLOCATING | WITHOUT_HEAP) if names[name] != 1]
    failed = bool(wrong)

    for problem in wrong:
        print(f"SWIFT PROGRAMS: FAIL {problem}")

    for path in paths:
        try:
            segments, unused = check(path.stem, path.read_bytes())
            parts = ", ".join(map(describe, segments))
            kept = f", {unused} bytes of ProcessInfo's metadata" if unused else ""
            print(f"SWIFT PROGRAMS: ok {path.stem}: {parts} bytes in the file and in memory, "
                  f"{sum(map(pages, segments))} pages{kept}")
        except Refused as problem:
            failed = True
            print(f"SWIFT PROGRAMS: FAIL {path.stem}: {problem}")

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
