"""Checks that a data disk's image holds exactly one installed program: the one it was given.

Usage:
    python3 -I Tests/ToolTests/check-program-disk.py <image> <name> <description> <executable>

The store takes the whole image. It is read by `Tools/read-store.py`, and the manifest here from the format's own
description (`Protocols/ProgramLibrary`): neither shares code with the tool that installed the program. The image and
the manifest must agree with the executable's own bytes.

Prints "PROGRAMS: ..." and exits 0, or 1 with what is wrong.
"""

import hashlib
import os
import runpy
import struct
import sys

TOOLS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Tools")
READER = runpy.run_path(os.path.join(TOOLS, "read-store.py"))
require = READER["require"]

# The collection, its entry with the list of programs, what the image's entry starts with, and the list's type.
COLLECTION, MANIFEST, IMAGE_PREFIX = "programs", "manifest", "image."
SCHEMA = ("programs.manifest", 1)

# The flag of a collection that keeps its older revisions.
KEEPS_HISTORY = 4

# One program in the list: the name, 32 bytes, and the description, its length first; then whether it reads its
# input, its image's size and SHA-256.
NAME_BYTES = 32
TAIL = struct.Struct("<BQ32s")


def programs_in(payload):
    """The programs a manifest lists."""
    (count,) = struct.unpack_from("<I", payload)
    offset, found = 4, []

    for _ in range(count):
        name = READER["name_in"](payload[offset:offset + NAME_BYTES])
        (size,) = struct.unpack_from("<I", payload, offset + NAME_BYTES)
        start = offset + NAME_BYTES + 4
        description = payload[start:start + size].decode("utf-8")
        found.append((name, description, *TAIL.unpack_from(payload, start + size)))
        offset = start + size + TAIL.size

    require(offset == len(payload), "the manifest goes on after its last program")
    return found


def entries_of(store):
    """The links of the newest entries of the programs' collection, by name; there may be no other collection."""
    root = store.object_at(store.current.heads, set())
    collections = store.rows("collections", root.links[0] if root.links else None, set())
    require([READER["name_in"](key) for key, _, _ in collections] == [COLLECTION], "there are other collections")
    _, (_, _, flags), entries = collections[0]
    require(not flags & KEEPS_HISTORY, "the programs keep their history")
    return {READER["name_in"](key): link for key, _, link in store.rows("entries", entries, set())}


def check(image, name, description, executable):
    """Raises StoreError for what is not as it should be, and returns the program's size."""
    with open(executable, "rb") as file:
        program = file.read()

    digest = hashlib.sha256(program)

    with open(image, "rb") as file:
        store = READER["Store"](file, 0, READER["blocks_after"](0, file))
        store.walk()
        values = entries_of(store)
        require(sorted(values) == [IMAGE_PREFIX + name, MANIFEST], f"the entries are {sorted(values)}")
        described = store.describe(values[IMAGE_PREFIX + name], set())
        manifest = store.object_at(values[MANIFEST], set())

    # What the reader says of a large value has its size and the hash of its bytes.
    require(described == f"large, {len(program)} bytes, {digest.hexdigest()}", f"the image is another: {described}")
    require((manifest.schema, manifest.version) == SCHEMA, f"the manifest is a {manifest.schema}")

    listed = programs_in(manifest.payload)
    require(listed == [(name, description, 0, len(program), digest.digest())], f"the manifest lists {listed}")
    return len(program)


def main(arguments):
    """Checks what the arguments say, and returns the exit status."""
    if len(arguments) != 4:
        print(__doc__, file=sys.stderr)
        return 2

    try:
        size = check(*arguments)
    except (READER["StoreError"], struct.error, KeyError, UnicodeDecodeError, OSError) as error:
        print(f"PROGRAMS: {arguments[0]}: {error}")
        return 1

    print(f"PROGRAMS: {arguments[0]} holds {arguments[1]}, {size} bytes, as it was given")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
