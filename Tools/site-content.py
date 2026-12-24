"""Compile the built-in web site into the StaticSite domain: its pages, and the Swift bird as a PNG.

Usage: site-content.py <SiteContent.swift>

Pages name the system as `{{system}}`, which becomes the shared system name, and refer to another file of
the site as `{{/site.css}}`, which becomes the path it is served at.

Tests import `resources()` to compare what the server sends with what the build made. `published()` gives
the same site as it is sent to the publisher in the guest.
"""
from pathlib import Path
import re
import runpy
import struct
import subprocess
import sys
import zlib

# The files of the site, by the path a request names them with.
PAGES = (
    ("/index.html", "text/html; charset=utf-8", "Site/index.html"),
    ("/site.css", "text/css; charset=utf-8", "Site/site.css"),
)

# What a page writes where the system's name goes, and where the path of another file does.
SYSTEM_PLACEHOLDER = b"{{system}}"
PATH_PLACEHOLDER = re.compile(rb"\{\{(/[^{}]*)\}\}")

# The media type of the files that may refer to others.
PAGE_TYPE = "text/html"

# The bird of the boot panel, and the cells of a block character: top left, top right, bottom left, bottom right.
BIRD = "Fonts/SwiftBird.txt"
QUADRANTS = {
    " ": (0, 0, 0, 0), "▘": (1, 0, 0, 0), "▝": (0, 1, 0, 0), "▀": (1, 1, 0, 0), "▖": (0, 0, 1, 0),
    "▌": (1, 0, 1, 0), "▞": (0, 1, 1, 0), "▛": (1, 1, 1, 0), "▗": (0, 0, 0, 1), "▚": (1, 0, 0, 1),
    "▐": (0, 1, 0, 1), "▜": (1, 1, 0, 1), "▄": (0, 0, 1, 1), "▙": (1, 0, 1, 1), "▟": (0, 1, 1, 1),
    "█": (1, 1, 1, 1),
}

# The pixels of one cell of a block character, on each side.
SCALE = 4

# Transparent, then the orange of Swift.
PALETTE = bytes((0, 0, 0, 0xF0, 0x51, 0x38))
TRANSPARENCY = bytes((0, 0xFF))

# The bytes of one line of the generated Swift array.
LINE_BYTES = 16


def chunk(kind, data):
    """One PNG chunk: its length, type, data and CRC (PNG specification, section 5.3)."""
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def bird():
    """The bird as an indexed PNG, the same bytes for the same text."""
    lines = Path(BIRD).read_text(encoding="utf-8").splitlines()
    width = max(map(len, lines))
    cells = [[QUADRANTS[c] for c in line.ljust(width)] for line in lines]
    rows = []
    for cell_row in cells:
        for half in (0, 1):
            row = []
            for cell in cell_row:
                for side in (0, 1):
                    row.extend([cell[2 * half + side]] * SCALE)
            rows.extend([bytes(row)] * SCALE)
    raw = b"".join(b"\0" + row for row in rows)
    header = struct.pack(">IIBBBBB", len(rows[0]), len(rows), 8, 3, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"PLTE", PALETTE)
            + chunk(b"tRNS", TRANSPARENCY) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def sources():
    """Every file of the site as it is written: its path, media type and bytes, with the system's name in them."""
    system = subprocess.run(["sh", "Tools/system-name.sh"], stdout=subprocess.PIPE, check=True).stdout.strip()
    found = [(path, kind, Path(source).read_bytes().replace(SYSTEM_PLACEHOLDER, system))
             for path, kind, source in PAGES]
    found.append(("/bird.png", "image/png", bird()))
    return found


def linked(files, address):
    """`files` at the paths `address` gives the ones that are no pages, with the pages referring to them there."""
    paths = {path: path if kind.startswith(PAGE_TYPE) else address(path, data) for path, kind, data in files}

    def refer(match):
        path = match[1].decode()
        if path not in paths:
            raise ValueError(f"a page refers to {path}, which the site does not have")
        return paths[path].encode()

    return [(paths[path], kind, PATH_PLACEHOLDER.sub(refer, data) if kind.startswith(PAGE_TYPE) else data)
            for path, kind, data in files]


def resources():
    """Every file of the built-in site: its path, media type and bytes."""
    return linked(sources(), lambda path, _: path)


def published():
    """The site as a publication: every file that is no page is at a path that names its version, so a page
    never gets one of another revision."""
    return linked(sources(), runpy.run_path(str(Path(__file__).with_name("site-format.py")))["versioned"])


def generate():
    yield "/// The files of the built-in site, which Tools/site-content.py made from Site/ and the Swift bird."
    yield "enum SiteContent {"
    yield "    /// Every file, made anew on each call."
    yield "    static func resources() -> [SiteResource] {"
    yield "        ["
    for path, kind, data in resources():
        yield f'            SiteResource(path: "{path}", type: "{kind}", bytes: {name(path)}()),'
    yield "        ]"
    yield "    }"
    for path, _, data in resources():
        yield ""
        yield f"    /// The bytes of {path}."
        yield f"    private static func {name(path)}() -> [UInt8] {{"
        yield "        ["
        for start in range(0, len(data), LINE_BYTES):
            yield "            " + " ".join(f"0x{byte:02X}," for byte in data[start:start + LINE_BYTES])
        yield "        ]"
        yield "    }"
    yield "}"


def name(path):
    """The Swift name of the function that gives the bytes at `path`."""
    parts = path.strip("/").replace("-", ".").split(".")
    return "file" + "".join(part.capitalize() for part in parts)


if __name__ == "__main__":
    Path(sys.argv[1]).parent.mkdir(parents=True, exist_ok=True)
    Path(sys.argv[1]).write_text("\n".join(generate()) + "\n")
