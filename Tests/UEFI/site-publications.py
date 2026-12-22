"""Write two publications of the site for the tests that serve it from a store.

Usage: site-publications.py <folder>

The second has another style sheet than the first, a file of several mebibytes and an empty one. A host test
makes a store of them, and the test of the served site compares with the same functions.
"""
from pathlib import Path
import random
import runpy
import sys

content = runpy.run_path("Tools/site-content.py")
writer = runpy.run_path("Tools/site-format.py")

# More than 48 runs of what one read of the store gives, and no whole number of them.
FILM_BYTES = 3 * 1024 * 1024 + 123


def site(style, *more):
    """The published site with `style` after its style sheet, and the files `more`."""
    sources = [(path, kind, data + style if path == "/site.css" else data) for path, kind, data in content["sources"]()]
    return content["linked"](sources, writer["versioned"]) + list(more)


def first():
    return site(b"/* first */\n")


def second():
    return site(b"", ("/film.bin", "application/octet-stream", random.Random(1).randbytes(FILM_BYTES)),
                ("/empty.txt", "text/plain; charset=utf-8", b""))


def main():
    folder = Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    for number, files in enumerate((first(), second()), 1):
        (folder / f"{number}.publication").write_bytes(writer["publication"](files))


if __name__ == "__main__":
    main()
