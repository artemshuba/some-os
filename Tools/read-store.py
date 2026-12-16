"""Reads the store on a disk image: the host's own reading, apart from the library's.

Usage:
    python3 -I Tools/read-store.py <image> [<first block> [<blocks>]]

The store starts at the image's block 256, where the storage domain keeps it, when no other is given, and
has every block from there to the image's end, when no number is.

Reads everything both protected publications of the store reach, and requires what the format promises:
two equal copies of every superblock, map, root and node; every object whole and sealed for the place it
lies in; trees in order, balanced and at least half full; a history for exactly the collections that
keep one; and every block that is reached in use by the maps of the current publication, and by those of
its own. No two objects share a block.

Prints what the store holds, a line for each entry of each revision of the current state, of the history
and of the state before, and "STORE: ..."; exits 0, or 1 with what is wrong.

The image may be sparse and as large as a real disk: only what is reached is read. The format is
`Libraries/StoreFormat`'s; its numbers are written here again on purpose, not read from there.
"""

import hashlib
import os
import struct
import sys

# The disk's first block that is the store's (`StorageDemonstration.firstBlock`).
FIRST_BLOCK = 256

BLOCK = 4096
DIGEST = 32
PAIR = 16
NAME = 32
NO_DIGEST = bytes(DIGEST)
NO_PAIR = bytes(PAIR)

# The zones' blocks, the maps under one map, and the versions of a map or a publication.
ZONE = 32_256
FANOUT = 100
SLOTS = 3
SCRATCH_PLANES = 2
MAP_BODY = 64
MAP_ENTRY = 40

# A superblock: the magic, the version, zero, the generation, the blocks, the heads' digest and the first
# checksum; the heads' places, the free blocks now and at the last sweep, the top map's entry, the
# checksum of the one before; the generations of both states, the older heads, the histories, and the
# last checksum.
SUPERBLOCK = struct.Struct("<8sIIQQ32s32s16sQQ40s32sQQ32s16s32s16s32s")
FIRST_CHECKED, LAST_CHECKED = 64, 312

# An object: its header, its links' digests, its payload, their places; at the end of its last block its
# own places and the checksum of everything before.
HEADER = struct.Struct("<8sII32sI12s")
SEAL = PAIR + DIGEST
MAXIMUM_LINKS = 512
MAXIMUM_BLOCKS = 16

# Each tree's payload bytes for a row and the bytes of its key.
TREES = {"entries": (32, 32), "history": (24, 8), "collections": (56, 32), "histories": (40, 32), "chunks": (8, 8)}
NODE_PREFIX = 8
MAXIMUM_DEPTH = 16
MAXIMUM_COLLECTIONS = 512
CHUNK_BYTES = 65_424


class StoreError(Exception):
    """What is wrong with the store."""


def require(condition, complaint):
    """Raises `complaint` unless `condition` holds."""
    if not condition:
        raise StoreError(complaint)


def sha(data):
    """The SHA-256 of `data`."""
    return hashlib.sha256(data).digest()


def blank(data):
    """Whether `data` is all zero."""
    return not any(data)


def name_in(field):
    """The name in a field of 32 bytes, zeros after it."""
    name = field.rstrip(b"\0")
    require(name and b"\0" not in name, "a name is empty or has a zero in it")
    return name.decode("utf-8")


class Locator:
    """Where one copy of an object lies."""

    def __init__(self, word):
        require(word != 0 and word >> 54 == 0, f"{word:#x} is no locator")
        self.block = word & (1 << 48) - 1
        self.count = (word >> 48 & 15) + 1
        self.has_links = bool(word >> 52 & 1)
        self.is_fragmented = bool(word >> 53 & 1)


class Geometry:
    """Where everything lies in a store of some number of blocks."""

    def __init__(self, count):
        require(256 <= count <= 1 << 48, "no store has so many blocks or so few")
        self.count = count
        self.levels = [-(-count // ZONE)]

        while self.levels[-1] > 1:
            self.levels.append(-(-self.levels[-1] // FANOUT))

        self.fixed = SLOTS * (1 + sum(self.levels))
        self.pool = range(self.fixed + SCRATCH_PLANES * self.levels[0], count - self.fixed)

    def map_blocks(self, level, index, slot):
        """The two blocks of slot `slot` of the map `index` in level `level`."""
        block = SLOTS * (1 + sum(self.levels[:level]) + index) + slot
        return block, self.count - 1 - block

    def interval(self, level, index):
        """The blocks under a map."""
        span = ZONE * FANOUT ** level
        return range(index * span, min(self.count, (index + 1) * span))

    def free_at_first(self, level, index):
        """The blocks under a map that objects may lie in."""
        blocks = self.interval(level, index)
        return range(max(blocks.start, self.pool.start), max(self.pool.start, min(blocks.stop, self.pool.stop)))


class Publication:
    """What one superblock says."""

    def __init__(self, data, slot, geometry):
        fields = SUPERBLOCK.unpack_from(data)
        (magic, version, zero, self.generation, count, heads, first_sum, heads_at, self.free, self.swept,
         self.map, self.before, self.state, self.older_state, older_heads, older_at, histories, histories_at,
         self.checksum) = fields
        require(magic == b"SWOSSTO1" and sha(data[:FIRST_CHECKED]) == first_sum, "not a superblock")
        require(version == 2, f"a superblock has version {version}")
        require(zero == 0 and sha(data[:LAST_CHECKED]) == self.checksum and blank(data[SUPERBLOCK.size:]),
                "a superblock is damaged")
        require(count == geometry.count, f"the store is of {count} blocks")
        require(self.generation >= 1 and self.generation % SLOTS == slot, "a superblock lies in another's slot")
        require(1 <= self.state <= self.generation and self.older_state < self.state
                and (self.older_state == 0) == (self.state == 1), "the states' generations are impossible")
        require((self.before == NO_DIGEST) == (self.generation == 1), "the publication before is missing")
        self.heads = (heads, heads_at)
        self.older = (older_heads, older_at) if self.older_state else None
        self.histories = (histories, histories_at) if histories != NO_DIGEST else None
        require(self.older or (older_heads, older_at) == (NO_DIGEST, NO_PAIR), "there is a state before the first")
        require(self.histories or histories_at == NO_PAIR, "histories have a place and no digest")

    def follows(self, before):
        """Whether a commit or maintenance makes this one from `before`."""
        kept = (self.state, self.heads, self.older_state, self.older) == (
            before.state, before.heads, before.older_state, before.older)
        committed = (self.state, self.older_state, self.older) == (self.generation, before.state, before.heads)
        return self.before == before.checksum and self.generation == before.generation + 1 and (kept or committed)


class StoredObject:
    """One object, with the places its links have."""

    def __init__(self, data, digest, places):
        magic, size, link_count, schema, version, zeros = HEADER.unpack_from(data)
        links_end = HEADER.size + link_count * DIGEST
        require(magic == b"SWOSOBJ1" and blank(zeros) and link_count <= MAXIMUM_LINKS, "an object has no header")
        require(links_end <= size <= len(data), "an object is longer than its blocks")
        places_end = size + link_count * PAIR
        require(-(-(places_end + SEAL) // BLOCK) * BLOCK == len(data), "an object has blocks it does not need")
        require(sha(data[:size]) == digest, "an object is not the one its link names")
        require(data[-SEAL:-DIGEST] == places, "an object is sealed for another place")
        require(sha(data[:-DIGEST]) == data[-DIGEST:], "an object's seal is broken")
        require(blank(data[places_end:-SEAL]), "the bytes after an object are not zero")
        self.schema, self.version = name_in(schema), version
        self.links = [(data[HEADER.size + at * DIGEST:HEADER.size + (at + 1) * DIGEST],
                       data[size + at * PAIR:size + (at + 1) * PAIR]) for at in range(link_count)]
        self.payload = data[links_end:size]


class Store:
    """The store on an image, read as far as its publications reach."""

    def __init__(self, file, first_block, count):
        self.file = file
        self.start = first_block
        self.geometry = Geometry(count)
        self.objects = {}
        self.owners = {}
        self.current, self.before = self.publications()

    def read(self, block, count=1):
        """The bytes of `count` blocks."""
        self.file.seek((self.start + block) * BLOCK)
        data = self.file.read(count * BLOCK)
        require(len(data) == count * BLOCK, f"the image ends before block {block + count}")
        return data

    def read_twice(self, primary, mirror, what):
        """The bytes both blocks hold."""
        data = self.read(primary)
        require(data == self.read(mirror), f"the copies of {what} at {primary} and {mirror} differ")
        return data

    # The publications and their maps

    def publications(self):
        """The current publication and the one before, None for the first one's."""
        found = {}

        for slot in range(SLOTS):
            data = self.read_twice(slot, self.geometry.count - 1 - slot, "a superblock")

            if not blank(data):
                one = Publication(data, slot, self.geometry)
                found[one.generation] = one

        require(found, "there is no superblock")
        newest = max(found)
        require(sorted(found) == list(range(max(1, newest - 2), newest + 1)), "a publication is missing")
        before = found.get(newest - 1)
        require(before is None or found[newest].follows(before), "a publication does not follow the one before")
        return found[newest], before

    def used_blocks(self, publication):
        """What tells whether a block is in use, by the maps of `publication`."""
        zones = {}
        free = self.read_map(publication.map, len(self.geometry.levels) - 1, 0, zones)
        require(free == publication.free, "the maps and the superblock count other free blocks")

        def is_used(block):
            bits = zones.get(block // ZONE)
            return bits is not None and bits[block % ZONE // 8] >> block % ZONE % 8 & 1

        return is_used

    def read_map(self, entry, level, index, zones):
        """How many blocks are free under the map that `entry` selects; adds the zones' bits."""
        first_free = self.geometry.free_at_first(level, index)

        if blank(entry):
            return len(first_free)

        word, digest = struct.unpack("<Q32s", entry)
        free, slot = word & (1 << 49) - 1, word >> 49
        require(slot < SLOTS, "a map's entry is impossible")
        data = self.read_twice(*self.geometry.map_blocks(level, index, slot), "a map")
        require(sha(data) == digest, f"map {index} of level {level} is not the one its entry names")

        blocks = self.geometry.interval(level, index)
        children = len(blocks) if level == 0 else min(FANOUT, self.geometry.levels[level - 1] - index * FANOUT)
        header = struct.pack("<8sQQQQ24x", b"SWOSMAP2", self.geometry.count, level, index, children)
        require(data[:MAP_BODY] == header, f"map {index} of level {level} has another header")
        body = data[MAP_BODY:]

        if level == 0:
            bits = int.from_bytes(body, "little")
            fixed = (1 << ZONE) - 1

            if first_free:
                fixed ^= (1 << len(first_free)) - 1 << first_free.start - blocks.start

            require(bits & fixed == fixed, f"zone {index} says that a fixed block is free")
            counted = ZONE - bin(bits).count("1")
            zones[index] = body
        else:
            require(blank(body[children * MAP_ENTRY:]), "a map has entries it should not")
            counted = sum(self.read_map(body[at * MAP_ENTRY:(at + 1) * MAP_ENTRY], level - 1,
                                        index * FANOUT + at, zones) for at in range(children))

        require(counted == free, f"map {index} of level {level} counts {counted} free blocks, its entry {free}")
        return free

    # Objects

    def object_at(self, link, reached):
        """The object `link` names; adds its blocks to `reached`."""
        digest, places = link
        require(digest != NO_DIGEST, "a link is empty")

        if link not in self.objects:
            self.objects[link] = self.read_object(digest, places)

        stored, blocks = self.objects[link]
        reached.update(blocks)
        return stored

    def read_object(self, digest, places):
        """The object at `places`, and the blocks it takes."""
        words = struct.unpack("<QQ", places)
        copies = [Locator(word) for word in words if word]
        require(words[0] and len({word >> 48 for word in words if word}) == 1, "an object's copies disagree")
        first = copies[0]

        if first.is_fragmented:
            require(len(copies) == 2, "a descriptor has no second copy")
            runs = self.read_descriptor(copies, digest, places)
            taken = [range(copy.block, copy.block + 1) for copy in copies] + runs
            data = b"".join(self.read(run.start, len(run)) for run in runs)
        else:
            taken = [range(copy.block, copy.block + copy.count) for copy in copies]
            data = self.read(first.block, first.count)

            if len(copies) == 2:
                require(first.count == 1, "an object of several blocks has a second copy")
                self.read_twice(first.block, copies[1].block, "an object")

        blocks = set()

        for run in taken:
            require(run.start in self.geometry.pool and run.stop <= self.geometry.pool.stop,
                    f"an object lies outside the pool, at {run.start}")

            for block in run:
                require(block not in self.owners, f"two objects lie at block {block}")
                self.owners[block] = digest
                blocks.add(block)

        stored = StoredObject(data, digest, places)
        require(bool(stored.links) == first.has_links, "an object's place is wrong about its links")
        internal = stored.schema.startswith("store.") and stored.schema != "store.chunk"
        require(internal == (len(copies) == 2 and not first.is_fragmented), f"a {stored.schema} has {len(copies)} copies")
        return stored, blocks

    def read_descriptor(self, copies, digest, places):
        """The runs of blocks of an object in pieces."""
        data = self.read_twice(copies[0].block, copies[1].block, "a descriptor")
        magic, own, named, count = struct.unpack_from("<8s16s32sQ", data)
        require((magic, own, named) == (b"SWOSFRG2", places, digest), "a descriptor is another object's")
        require(2 <= count <= MAXIMUM_BLOCKS and sha(data[:4064]) == data[4064:], "a descriptor is damaged")
        require(blank(data[64 + 8 * count:4064]), "a descriptor has more pieces than it says")
        runs = [Locator(word) for word in struct.unpack_from(f"<{count}Q", data, 64)]
        require(not any(run.is_fragmented or run.has_links for run in runs), "a piece is no plain run")
        require(sum(run.count for run in runs) == copies[0].count, "the pieces are not the whole object")
        return [range(run.block, run.block + run.count) for run in runs]

    # Trees

    def rows(self, tree, root, reached):
        """Every row of the tree: the key, the rest of its payload, and what gives its next link."""
        return self.node(tree, root, None, None, None, reached) if root else []

    def node(self, tree, link, height, first, end, reached):
        """The rows under one node, which must be `height` above the leaves and hold keys from `first`
        to before `end`; None where its parent does not say."""
        row_bytes, key_bytes = TREES[tree]
        stored = self.object_at(link, reached)
        require((stored.schema, stored.version) == ("store." + tree, 1), f"a node of {tree} is a {stored.schema}")
        its_height, count, zeros = struct.unpack_from("<HHI", stored.payload)
        require(zeros == 0 and count > 0 and its_height < MAXIMUM_DEPTH, "a node's payload is damaged")
        require(height in (None, its_height), "a node lies at another height")

        size = key_bytes if its_height else row_bytes
        require(len(stored.payload) == NODE_PREFIX + count * size, "a node has other bytes than its rows")
        capacity = (BLOCK - HEADER.size - SEAL - NODE_PREFIX) // (size + DIGEST + PAIR)
        require(count <= capacity, "a node has too many rows")
        require(count >= capacity // 2 if height is not None else not its_height or count > 1, "a node is too empty")

        fields = [stored.payload[at:at + size] for at in range(NODE_PREFIX, len(stored.payload), size)]
        keys = [self.key(field[:key_bytes]) for field in fields]
        require(all(one < other for one, other in zip(keys, keys[1:])), "a node's keys are out of order")
        require(first in (None, keys[0]) and (end is None or keys[-1] < end), "a node has another's keys")

        if its_height:
            require(len(stored.links) == count, "a node has other links than children")
            return [row for at in range(count)
                    for row in self.node(tree, stored.links[at], its_height - 1, keys[at],
                                         keys[at + 1] if at + 1 < count else end, reached)]

        links = iter(stored.links)
        rows = []

        for key, field in zip(keys, fields):
            words = struct.unpack(f"<{(size - key_bytes) // 8}Q", field[key_bytes:])
            has_link = words[-1] & 1 if words else True
            rows.append((key, words, next(links, None) if has_link else None))
            require(not has_link or rows[-1][2] is not None, "a row has no link where it should")

        require(next(links, None) is None, "a leaf has more links than its rows")
        return rows

    @staticmethod
    def key(field):
        """A key's value, in the order keys have."""
        if len(field) == 8:
            return struct.unpack("<Q", field)[0]

        name_in(field)
        return field

    # What clients keep

    def entries(self, link, reached):
        """What the entries in the tree `link` are, each with a description of its value."""
        return [(name_in(key), self.describe(value, reached)) for key, _, value in self.rows("entries", link, reached)]

    def describe(self, link, reached):
        """What the value `link` is, with everything it links to."""
        stored = self.object_at(link, reached)

        for child in stored.links if stored.schema != "store.large" else []:
            self.describe(child, reached)

        if stored.schema == "store.large":
            return self.describe_large(stored, reached)

        require(not stored.schema.startswith("store."), f"an entry is a {stored.schema}")

        if stored.schema != "sample.document":
            return f"{stored.schema} {len(stored.payload)} bytes"

        # The document of the library's tests: its title, its count of changes and its body.
        (size,) = struct.unpack_from("<I", stored.payload)
        title, changes, _, body_size = struct.unpack_from(f"<{size}sqBI", stored.payload, 4)
        return f"{title.decode('utf-8')}, {changes} changes, {body_size} bytes"

    def describe_large(self, stored, reached):
        """What a value of many pieces is."""
        checksum = hashlib.sha256()

        for piece in self.pieces_of(stored, reached):
            checksum.update(piece)

        (size,) = struct.unpack("<Q", stored.payload)
        return f"large, {size} bytes, {checksum.hexdigest()}"

    def pieces_of(self, stored, reached):
        """The bytes of the large value whose object is `stored`, a piece at a time."""
        (size,) = struct.unpack("<Q", stored.payload)
        require(len(stored.links) == (size > 0), "a large value has other links than its tree")
        rows = self.rows("chunks", stored.links[0] if size else None, reached)
        require([key for key, _, _ in rows] == list(range(-(-size // CHUNK_BYTES))), "a large value has holes")

        for key, _, link in rows:
            chunk = self.object_at(link, reached)
            require((chunk.schema, chunk.links) == ("store.chunk", []), "a large value's piece is something else")
            require(len(chunk.payload) == min(CHUNK_BYTES, size - key * CHUNK_BYTES), "a piece has another size")
            yield chunk.payload

    def collections(self, root, generation, reached):
        """The collections of the state of `generation` whose heads are `root`."""
        stored = self.object_at(root, reached)
        (count,) = struct.unpack("<Q", stored.payload)
        require((stored.schema, stored.version) == ("store.root", 1), "a root is something else")
        require(count <= MAXIMUM_COLLECTIONS and len(stored.links) == (count > 0), "a root is damaged")
        found = {}

        for key, (revision, made, flags), entries in self.rows(
                "collections", stored.links[0] if count else None, reached):
            require(revision >= 1 and 2 <= made <= generation and flags & ~5 == 0, "a collection is damaged")
            found[name_in(key)] = (revision, made, bool(flags & 4), self.entries(entries, reached))

        require(len(found) == count, "the root counts other collections")
        return found

    def history(self, publication, heads, reached):
        """The older revisions of every collection of `heads` that keeps them."""
        found = {}

        for key, (flags,), revisions in self.rows("histories", publication.histories, reached):
            require(flags & ~1 == 0, "a history's flags are impossible")
            name = name_in(key)
            require(name in heads and heads[name][2], f"{name} has a history and keeps none")
            found[name] = []
            last_made = 1

            for revision, (made, entry_flags), entries in self.rows("history", revisions, reached):
                require(last_made < made < heads[name][1] and 1 <= revision < heads[name][0] and entry_flags < 2,
                        f"{name}'s history is out of order")
                last_made = made
                found[name].append((revision, made, self.entries(entries, reached)))

        require(sorted(found) == sorted(name for name, head in heads.items() if head[2]), "a history is missing")
        return found

    def walk(self):
        """Reads everything, and gives the lines that say what the store holds."""
        lines = []
        is_used_now = self.used_blocks(self.current)

        for publication in filter(None, (self.before, self.current)):
            reached = set()
            lines = [f"generation {publication.generation}, state {publication.state}"]
            heads = self.collections(publication.heads, publication.state, reached)

            for name, (revision, made, keeps, entries) in heads.items():
                lines.append(f"{name} {revision}{'' if keeps else ' alone'}, made in {made}")
                lines += [f"  {entry}: {value}" for entry, value in entries]

            for name, revisions in self.history(publication, heads, reached).items():
                for revision, made, entries in revisions:
                    lines.append(f"{name} {revision} before, made in {made}")
                    lines += [f"  {entry}: {value}" for entry, value in entries]

            if publication.older:
                lines.append(f"state {publication.older_state} before")

                for name, (revision, _, _, entries) in self.collections(
                        publication.older, publication.older_state, reached).items():
                    lines.append(f"{name} {revision}")
                    lines += [f"  {entry}: {value}" for entry, value in entries]

            is_used = self.used_blocks(publication)
            lost = [block for block in reached if not (is_used(block) and is_used_now(block))]
            require(not lost, f"block {min(lost, default=0)} is reached and free")

        return lines


def blocks_after(first, file):
    """How many whole blocks the image has from `first` on."""
    return max(0, os.fstat(file.fileno()).st_size // BLOCK - first)


def main(arguments):
    """Reads the store the arguments say, and returns the exit status."""
    if not (1 <= len(arguments) <= 3 and all(argument.isdecimal() for argument in arguments[1:])):
        print("usage: read-store.py <image> [<first block> [<blocks>]]", file=sys.stderr)
        return 2

    first = int(arguments[1]) if len(arguments) > 1 else FIRST_BLOCK

    try:
        with open(arguments[0], "rb") as file:
            count = int(arguments[2]) if len(arguments) > 2 else blocks_after(first, file)
            store = Store(file, first, count)
            lines = store.walk()
    except (StoreError, struct.error, KeyError, UnicodeDecodeError) as error:
        print(f"STORE: {arguments[0]}: {error}")
        return 1

    print("\n".join(lines))
    print(f"STORE: {len(store.objects)} objects in {len(store.owners)} of {store.geometry.count} blocks, "
          f"{store.current.free} free, every one whole")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
