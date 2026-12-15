"""Reads the store on a disk image: the host's own reading of the format, apart from the kernel's.

Usage:
    python3 -I Tools/read-store.py show <image>
    python3 -I Tools/read-store.py check <image> <boots>

`show` reads the whole store, as the storage domain does when it opens it, and prints its collections
and their history. It requires what the format promises: a whole current superblock; every object up
to the tail whole, in blocks whose spare bytes are zero, and there only once; every link to an object
before it; and every older revision still there.

`check` requires in addition what the author domain leaves after <boots> boots on the image that began
blank (`Domains/Author/Author.swift`): a revision for each commit, the document's editions, and not one
object more than that takes, so equal values lie there once.

Prints "STORE: ..." and exits 0, or 1 with what is wrong. The format is `Libraries/StoreFormat`'s,
described in docs/ARCHITECTURE.md; its numbers are written here again on purpose, not read from there.
"""

import hashlib
import struct
import sys

# Where the store lies on the disk, in blocks (`StorageDemonstration.firstBlock` and `blockCount`).
FIRST_BLOCK = 256
BLOCK_COUNT = 768

# The bytes of a block, the blocks of the two superblocks, and the most blocks an object takes.
BLOCK_BYTE_COUNT = 4096
SUPERBLOCK_COUNT = 2
MAXIMUM_OBJECT_BLOCK_COUNT = 16

# What a superblock holds: the magic, the format's version, 32 bits of zero, the generation, the
# store's blocks, its tail and its root; then the SHA-256 of all that.
SUPERBLOCK = struct.Struct("<8sIIQII32s32s")
SUPERBLOCK_CHECKED_BYTE_COUNT = 64
SUPERBLOCK_MAGIC = b"SWOSSTO1"
FORMAT_VERSION = 1

# An object's header: the magic, the object's bytes, its links, its schema's name and version, and 12
# bytes of zero. The links follow, then the payload.
HEADER = struct.Struct("<8sII32sI12s")
HEADER_MAGIC = b"SWOSOBJ1"
DIGEST_BYTE_COUNT = 32
NAME_BYTE_COUNT = 32

# The store's own schemas.
ROOT_SCHEMA = ("store.root", 1)
COLLECTION_SCHEMA = ("store.collection", 1)

# What the author writes (`Domains/Author`).
AUTHORS_COLLECTION = "author"
DOCUMENT_SCHEMA = ("author.document", 1)
PASSAGE_SCHEMA = ("author.passage", 1)
TITLE = "Welcome to SwiftOS"
TEXT = "What is kept is named by its own bytes, and nothing kept is ever changed.\n" * 120

# How many commits the author makes in a boot: the next edition, and the draft's removal.
COMMITS_PER_BOOT = 2

# The objects the author's boots leave: once, the root of the format, the text, and the text and the
# document of the transaction it dropped; and in each boot a document and, for each commit, a
# collection and a root.
OBJECTS_ONCE = 4
OBJECTS_PER_BOOT = 1 + 2 * COMMITS_PER_BOOT


class StoreError(Exception):
    """What is wrong with the store."""


def require(condition, complaint):
    """Raises `complaint` unless `condition` holds."""
    if not condition:
        raise StoreError(complaint)


def name_in(field):
    """The name in a field of 32 bytes, zeros after it."""
    name = field.rstrip(b"\0")
    require(name and b"\0" not in name, "a name is empty or has a zero in it")
    return name.decode("utf-8")


class StoredObject:
    """One object of the log."""

    def __init__(self, data):
        magic, byte_count, link_count, schema, version, reserved = HEADER.unpack_from(data)
        links_end = HEADER.size + link_count * DIGEST_BYTE_COUNT
        require(magic == HEADER_MAGIC, "an object has no header")
        require(reserved == bytes(len(reserved)), "an object's reserved bytes are not zero")
        require(links_end <= byte_count <= len(data), "an object is longer than it can be")
        require(byte_count <= MAXIMUM_OBJECT_BLOCK_COUNT * BLOCK_BYTE_COUNT, "an object is too large")

        self.digest = hashlib.sha256(data[:byte_count]).digest()
        self.schema = (name_in(schema), version)
        self.links = [data[start:start + DIGEST_BYTE_COUNT]
                      for start in range(HEADER.size, links_end, DIGEST_BYTE_COUNT)]
        self.payload = data[links_end:byte_count]
        self.block_count = -(-byte_count // BLOCK_BYTE_COUNT)
        spare = data[byte_count:self.block_count * BLOCK_BYTE_COUNT]
        require(spare == bytes(len(spare)), "the bytes after an object are not zero")

    def names(self, start):
        """The names in the payload from `start`, each with the object of the link at its place."""
        field = self.payload[start:]
        require(len(field) == len(self.links) * NAME_BYTE_COUNT, "names and links differ in number")
        names = [name_in(field[at:at + NAME_BYTE_COUNT]) for at in range(0, len(field), NAME_BYTE_COUNT)]
        require(all(one.encode() < next_one.encode() for one, next_one in zip(names, names[1:])),
                "names are out of order")
        return dict(zip(names, self.links))


class Revision:
    """One revision of a collection."""

    def __init__(self, stored):
        require(stored.schema == COLLECTION_SCHEMA, "a collection is something else")
        self.number, has_previous = struct.unpack_from("<QB", stored.payload)
        require(has_previous in (0, 1), "a collection's payload is damaged")
        start = struct.calcsize("<QB")
        self.previous = stored.payload[start:start + DIGEST_BYTE_COUNT] if has_previous else None
        self.entries = stored.names(start + (DIGEST_BYTE_COUNT if has_previous else 0))


class Store:
    """The store on an image, read whole."""

    def __init__(self, image):
        start = FIRST_BLOCK * BLOCK_BYTE_COUNT
        self.blocks = image[start:start + BLOCK_COUNT * BLOCK_BYTE_COUNT]
        require(len(self.blocks) == BLOCK_COUNT * BLOCK_BYTE_COUNT, "the image is too short for a store")
        self.generation, self.tail, root = self.current_superblock()
        self.objects = self.read_log()
        self.collections = self.read_collections(root)

    def current_superblock(self):
        """The generation, the tail and the root of the newer whole superblock."""
        whole = []

        for block in range(SUPERBLOCK_COUNT):
            data = self.blocks[block * BLOCK_BYTE_COUNT:(block + 1) * BLOCK_BYTE_COUNT]
            magic, version, reserved, generation, block_count, tail, root, checksum = SUPERBLOCK.unpack_from(data)

            if (magic != SUPERBLOCK_MAGIC
                    or hashlib.sha256(data[:SUPERBLOCK_CHECKED_BYTE_COUNT]).digest() != checksum):
                continue

            require(version == FORMAT_VERSION and reserved == 0, "a superblock has an unknown format")
            require(generation % SUPERBLOCK_COUNT == block, "a superblock lies in the other one's block")
            require(block_count == BLOCK_COUNT and SUPERBLOCK_COUNT < tail <= block_count,
                    "a superblock's numbers are impossible")
            whole.append((generation, tail, root))

        require(whole, "there is no whole superblock")
        return max(whole)

    def read_log(self):
        """Every object up to the tail, by its digest."""
        objects = {}
        block = SUPERBLOCK_COUNT

        while block < self.tail:
            stored = StoredObject(self.blocks[block * BLOCK_BYTE_COUNT:self.tail * BLOCK_BYTE_COUNT])
            require(stored.digest not in objects, f"the object at block {block} is there twice")
            require(all(link in objects for link in stored.links),
                    f"the object at block {block} links to one that is not before it")
            objects[stored.digest] = stored
            block += stored.block_count

        return objects

    def read_collections(self, root):
        """Every collection of the root, as its revisions, the newest first."""
        require(root in self.objects, "the root is not in the log")
        stored = self.objects[root]
        require(stored.schema == ROOT_SCHEMA, "the root is something else")
        return {name: self.read_history(digest) for name, digest in stored.names(0).items()}

    def read_history(self, newest):
        """The revisions from the collection `newest` back to the first."""
        revisions = []
        digest = newest

        while digest is not None:
            require(digest in self.objects, "an older revision is not in the log")
            revision = Revision(self.objects[digest])
            require(not revisions or revision.number == revisions[-1].number - 1, "a revision is missing")
            revisions.append(revision)
            digest = revision.previous

        require(revisions[-1].number == 1, "the first revision is missing")
        return revisions


def document(store, digest):
    """The title, the edition and the text of the author's document `digest`."""
    stored = store.objects[digest]
    require(stored.schema == DOCUMENT_SCHEMA and len(stored.links) == 1, "the document is something else")
    (title_byte_count,) = struct.unpack_from("<I", stored.payload)
    title, edition = struct.unpack(f"<4x{title_byte_count}sQ", stored.payload)

    passage = store.objects[stored.links[0]]
    require(passage.schema == PASSAGE_SCHEMA, "the document's text is something else")
    (text_byte_count,) = struct.unpack_from("<I", passage.payload)
    (text,) = struct.unpack(f"<4x{text_byte_count}s", passage.payload)
    return title.decode("utf-8"), edition, text.decode("utf-8")


def check(store, boots):
    """Requires what the author leaves after `boots` boots."""
    commits = boots * COMMITS_PER_BOOT
    require(store.generation == 1 + commits, f"the store had {store.generation - 1} commits, not {commits}")
    require(list(store.collections) == [AUTHORS_COLLECTION], "the collections are not the author's one")

    expected = OBJECTS_ONCE + boots * OBJECTS_PER_BOOT
    require(len(store.objects) == expected, f"the store holds {len(store.objects)} objects, not {expected}")

    revisions = store.collections[AUTHORS_COLLECTION]
    require(len(revisions) == commits, f"the collection has {len(revisions)} revisions, not {commits}")

    for revision in revisions:
        edition = (revision.number + 1) // COMMITS_PER_BOOT
        has_draft = revision.number % COMMITS_PER_BOOT == 1
        names = {"draft", "welcome"} if has_draft else {"welcome"}
        require(set(revision.entries) == names, f"revision {revision.number} has other entries")
        require(len(set(revision.entries.values())) == 1, f"revision {revision.number}'s draft differs")
        require(document(store, revision.entries["welcome"]) == (TITLE, edition, TEXT),
                f"revision {revision.number} does not hold edition {edition} as written")


def show(store):
    """Prints the store's collections and their history."""
    for name, revisions in store.collections.items():
        for revision in revisions:
            entries = ", ".join(f"{entry} {digest.hex()[:12]}" for entry, digest in revision.entries.items())
            print(f"  {name} {revision.number}: {entries or 'empty'}")


def main(arguments):
    if not (len(arguments) == 2 and arguments[0] == "show"
            or len(arguments) == 3 and arguments[0] == "check" and arguments[2].isdecimal()):
        print("usage: read-store.py show <image> | check <image> <boots>", file=sys.stderr)
        return 2

    with open(arguments[1], "rb") as file:
        image = file.read()

    try:
        store = Store(image)

        if arguments[0] == "check":
            check(store, int(arguments[2]))
    except (StoreError, struct.error, KeyError, UnicodeDecodeError) as error:
        print(f"STORE: {arguments[1]}: {error}")
        return 1

    print(f"STORE: {len(store.objects)} objects in {store.tail} of {BLOCK_COUNT} blocks after "
          f"{store.generation - 1} commits, every one whole")

    if arguments[0] == "show":
        show(store)

    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
