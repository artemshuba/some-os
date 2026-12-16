"""Compile uniform, byte-padded BDF rows into the ConsoleBitmap subset (SIL OFL 1.1)."""
import gzip
from pathlib import Path
import sys


# Slots 32–126 are ASCII. Only the terminal can place the extra 16 glyphs.
BLOCKS = "▘▝▀▖▌▞▛▗▚▐▜▄▙▟█"
CODES = [*range(32, 127), *map(ord, BLOCKS + "─")]


def bird():
    lines = Path("Fonts/SwiftBird.txt").read_text(encoding="utf-8").splitlines()
    if len(lines) != 14 or max(map(len, lines)) != 32:
        raise ValueError("the boot panel expects a 32 by 14 character bird")
    for line in lines:
        if not set(line) <= set(BLOCKS + " "):
            raise ValueError("unexpected character in the boot logo")
        yield [32 + CODES.index(ord(c)) for c in line.ljust(32)]


def rows(width, height):
    source = Path(f"Fonts/Terminus/ter-u{height}n.bdf.gz")
    with gzip.open(source, "rt", encoding="ascii") as stream:
        text = stream.read()
    bounds = text.split("FONTBOUNDINGBOX ", 1)[1].splitlines()[0]
    if list(map(int, bounds.split()[:2])) != [width, height]:
        raise ValueError(f"{source}: wrong dimensions")
    glyphs = {}
    for entry in text.split("\nSTARTCHAR ")[1:]:
        code = int(entry.split("\nENCODING ", 1)[1].splitlines()[0])
        if code not in CODES:
            continue
        lines = entry.split("\nBITMAP\n")[1].split("\nENDCHAR")[0].splitlines()
        if (len(lines) != height or f"\nBBX {bounds}\n" not in entry or code in glyphs
                or any(len(row) != 2 * ((width + 7) // 8) for row in lines)):
            raise ValueError(f"{source}: bad glyph {code}")
        glyphs[code] = [int(row.ljust(4, "0"), 16) for row in lines]
    for code in CODES:
        yield from glyphs[code]


def generate():
    yield "/// ConsoleBitmap, Copyright (C) 2020 Dimitar Toshkov Zhekov. See Fonts/Terminus/OFL.txt."
    yield "enum ConsoleBitmap {"
    yield f"    static let rule: UInt8 = {32 + CODES.index(ord('─'))}"
    yield "    static func bird() -> [[UInt8]] { ["
    for line in bird():
        yield f"        {line},"
    yield "    ] }"
    yield "    static func rows(height: Int) -> [UInt16] {"
    yield "        switch height {"
    for height in (16, 20, 24, 32):
        yield f"        case {height}: return ["
        data = list(rows(height // 2, height))
        for index in range(0, len(data), 12):
            yield "            " + "".join(f"{word}," for word in data[index:index + 12])
        yield "        ]"
    yield '        default: preconditionFailure("unsupported font size")'
    yield "        }"
    yield "    }"
    yield "}"


if __name__ == "__main__":
    Path(sys.argv[1]).write_text("\n".join(generate()) + "\n")
