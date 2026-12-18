"""Checks the store that a boot left on its disk image: that all of it is whole, and that its clients' values
are exactly those they say they committed, from the store's first block to its last.

Usage:
    python3 -I Tests/Boot/check-store.py author <image> <boots>
    python3 -I Tests/Boot/check-store.py old-author <image> <boots>
    python3 -I Tests/Boot/check-store.py holed-author <image> <boots>
    python3 -I Tests/Boot/check-store.py hoarder <image>
    python3 -I Tests/Boot/check-store.py churner <image> <rounds>
    python3 -I Tests/Boot/check-store.py streamer <image> <rounds>
    python3 -I Tests/Boot/check-store.py replayer <image> <serial log>

`author` requires what `Tests/Guest/Domains/Author` leaves after as many boots, or rounds of its storage domain, on one
image: every revision of each, with its edition. A commit that was lost shows as a revision missing, one done twice as a
revision too many. `old-author` requires it after so many boots that the store had to let old revisions go: as many
commits, and every revision that is left whole. `holed-author` requires that on an image which held a store with no two
free blocks side by side before the first boot (`StoreImageTests.aStoreWithHolesAlone`), where all revisions may be
left: what was there is there still, and the author's text lies in pieces.

`hoarder` requires what `Tests/Guest/Domains/Hoarder` leaves on a disk that is all the store's. `churner` requires what
`Tests/Guest/Domains/Churner` leaves there after as many rounds in which the storage domain made room: every commit
once, each revision that is kept with its own page, and no leaf left. `streamer` requires what
`Tests/Guest/Domains/Streamer` leaves there after as many commits: in each revision that is kept, every byte of its
films. `replayer` requires the collections of each trace at the revisions that `Tests/Guest/Domains/Replayer` says in
the boot's log it left them at.

The store is read by `Tools/read-store.py`, which shares no code with the one that wrote it. Prints
"STORE: ..." and exits 0, or 1 with what is wrong.
"""

import os
import re
import runpy
import struct
import subprocess
import sys

TOOLS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Tools")
SYSTEM_NAME = subprocess.check_output(["sh", os.path.join(TOOLS, "system-name.sh")], text=True).strip()
READER = runpy.run_path(os.path.join(TOOLS, "read-store.py"))
require = READER["require"]
name_in = READER["name_in"]

# What the author writes: its document, with the passage it links to, which it changes by the edition alone.
TITLE = f"Welcome to {SYSTEM_NAME}"
TEXT = "What is kept is named by its own bytes, and nothing kept is ever changed.\n" * 120

# What the author keeps from the reader, in a collection of its own, which keeps no history.
DIARY_TEXT = "Nobody but me can read this."

# How many commits the author makes in a boot: the next edition, the draft's removal, and the way back to the
# first revision; and what else there is once: the store's first publication, and the diary's commit.
COMMITS_PER_BOOT = 3
PUBLICATIONS_ONCE = 2

# What the hoarder commits. The notes one session is shown and the names one transaction changes; the
# collection whose entries it doubles, with their number in each of its revisions; and the others.
NOTE_COUNT = 256
CHANGE_COUNT = 512
HOARD = "hoard"
HOARD_ENTRY_COUNTS = [512, 1024, 512, 1024, 1024]
OTHER_HOARDS = ["hoard 2", "hoard 3", "hoard 4"]
HOARDERS_PUBLICATION_COUNT = 1 + len(HOARD_ENTRY_COUNTS) + len(OTHER_HOARDS)

# What the store with holes alone held: a note between any two holes, and two papers in pieces, with the bytes of
# their bodies.
HOLES, PAPERS = "holes", "papers"
PAPER_SIZES = {"follower": 6_000, "large": 62_000}

# The churner's collections, the commits it makes to the first in a round, and the bytes of its pages.
LEDGER, SCRATCH = "ledger", "scratch"
COMMITS_PER_ROUND = 60
PAGE_SIZE = 9_000

# The collection that the replayer's traces lie in, and the line in which it says where it left those of one.
TRACES = "traces"
TRACE_LEFT = re.compile(rf"^{re.escape(SYSTEM_NAME)}: domain replayer: left trace (\d+) at revisions((?: \d+)+)$", re.MULTILINE)

# The streamer's collection, and its films (`Tests/Guest/Domains/Streamer/Film.swift`): the bytes of a piece, of a film
# as it was shot and of what a cut keeps of it, changes in it and puts at its end; and how its bytes are made.
FILMS = "films"
PIECE = 65_424
FILM_SIZE = 260 * PIECE + 1_234
KEPT_SIZE = 258 * PIECE + 77
CHANGED = range(100 * PIECE - 1_000, 100 * PIECE + 2_000)
ENDING_SIZE = 5_000
TAKES_PER_FILM = 4
WORD_FACTOR = 0x9E3779B97F4A7C15


class Collection:
    """What the store keeps of one collection."""

    def __init__(self, store, revision, keeps_history, entries):
        self.revision = revision
        self.keeps_history = keeps_history
        self.revisions = {revision: entries_of(store, entries)}


def entries_of(store, root):
    """The links of the entries in the tree `root`, by their names."""
    return {name_in(key): link for key, _, link in store.rows("entries", root, set())}


def collections(store):
    """The collections of the newest state, with every revision they keep."""
    heads = store.object_at(store.current.heads, set())
    found = {}

    for key, (revision, _, flags), entries in store.rows("collections", heads.links[0], set()):
        found[name_in(key)] = Collection(store, revision, bool(flags & 4), entries)

    for key, _, revisions in store.rows("histories", store.current.histories, set()):
        for revision, _, entries in store.rows("history", revisions, set()):
            found[name_in(key)].revisions[revision] = entries_of(store, entries)

    return found


def text_of(store, link):
    """The text of the author's passage `link`."""
    stored = store.object_at(link, set())
    require((stored.schema, stored.version) == ("author.passage", 1), "a text is something else")
    (size,) = struct.unpack_from("<I", stored.payload)
    (text,) = struct.unpack(f"<4x{size}s", stored.payload)
    return text.decode("utf-8")


def document(store, link):
    """The title, the edition and the text of the author's document `link`."""
    stored = store.object_at(link, set())
    require((stored.schema, stored.version) == ("author.document", 1), "the document is something else")
    (size,) = struct.unpack_from("<I", stored.payload)
    title, edition = struct.unpack(f"<4x{size}sQ", stored.payload)
    (passage,) = stored.links
    return title.decode("utf-8"), edition, text_of(store, passage)


def note(store, link):
    """The number of the hoarder's note `link`."""
    stored = store.object_at(link, set())
    require((stored.schema, stored.version) == ("hoarder.note", 1), "a note is something else")
    return struct.unpack("<Q", stored.payload)[0]


def check_author(store, boots):
    """Requires what the author leaves after `boots` boots."""
    commits = boots * COMMITS_PER_BOOT
    found = collections(store)
    require(store.current.generation == PUBLICATIONS_ONCE + commits,
            f"the store was published {store.current.generation} times, not {PUBLICATIONS_ONCE + commits}")
    require(sorted(found) == ["author", "diary"], "the collections are not the author's two")

    documents = found["author"]
    require(documents.keeps_history and sorted(documents.revisions) == list(range(1, commits + 1)),
            f"the collection has the revisions {sorted(documents.revisions)}, not {commits}")

    for revision, entries in documents.revisions.items():
        boot, commit = divmod(revision - 1, COMMITS_PER_BOOT)
        edition = 1 if commit == 2 else boot + 1
        names = {"welcome"} if commit == 1 else {"draft", "welcome"}
        require(set(entries) == names, f"revision {revision} has other entries")
        require(len({digest for digest, _ in entries.values()}) == 1, f"revision {revision}'s draft differs")
        require(document(store, entries["welcome"]) == (TITLE, edition, TEXT),
                f"revision {revision} does not hold edition {edition} as written")

    # The first root's second copy, which nothing has taken the place of: the store has its last block.
    require(store.read(store.geometry.pool.stop - 1).startswith(b"SWOSOBJ1"), "the last block holds no object")

    diary = found["diary"]
    require(not diary.keeps_history and list(diary.revisions) == [1], "the diary has a history")
    require(list(diary.revisions[1]) == ["page"] and text_of(store, diary.revisions[1]["page"]) == DIARY_TEXT,
            "the diary says something else")


def check_old_author(store, boots):
    """Requires what the author leaves after `boots` boots, when old revisions went to make room."""
    found = collections(store)
    require(sorted(found) == ["author", "diary"], "the collections are not the author's two")
    check_kept_revisions(store, found, boots)
    left = len(found["author"].revisions)
    require(left < boots * COMMITS_PER_BOOT, f"all {left} revisions are left")


def check_kept_revisions(store, found, boots):
    """Requires the author's commits of `boots` boots in `found`, some of whose revisions may have gone."""
    commits = boots * COMMITS_PER_BOOT
    documents = found["author"]
    require(documents.revision == commits, f"the collection is at revision {documents.revision}, not {commits}")
    require(len(documents.revisions) > 1, "no older revision is left")

    for revision, entries in documents.revisions.items():
        title, edition, text = document(store, entries["welcome"])
        require((title, text) == (TITLE, TEXT) and 1 <= edition <= boots, f"revision {revision} is not as written")

    require(text_of(store, found["diary"].revisions[1]["page"]) == DIARY_TEXT, "the diary says something else")


def is_in_pieces(link):
    """Whether the object `link` names lies in pieces."""
    return READER["Locator"](struct.unpack("<QQ", link[1])[0]).is_fragmented


def sample(store, link):
    """The title and the body of the library's tests' document `link`."""
    stored = store.object_at(link, set())
    require((stored.schema, stored.version) == ("sample.document", 2), "a document is something else")
    (title_size,) = struct.unpack_from("<I", stored.payload)
    title, _, _, body_size = struct.unpack_from(f"<4x{title_size}sq?I", stored.payload)
    start = struct.calcsize(f"<4x{title_size}sq?I")
    return title.decode("utf-8"), stored.payload[start:start + body_size]


def check_holed_author(store, boots):
    """Requires what the author leaves after `boots` boots on a store that had holes alone."""
    found = collections(store)
    require(sorted(found) == ["author", "diary", HOLES, PAPERS], "the collections are not the author's and the image's")
    check_kept_revisions(store, found, boots)

    for entries in found["author"].revisions.values():
        (passage,) = store.object_at(entries["welcome"], set()).links
        require(is_in_pieces(passage), "the author's text found a run of blocks where there was none")

    for name, size in PAPER_SIZES.items():
        link = found[PAPERS].revisions[1][name]
        title, body = sample(store, link)
        require(is_in_pieces(link) and (title, len(body)) == (name, size), f"the paper {name} is not as it was")

    for name, link in found[HOLES].revisions[1].items():
        require(sample(store, link) == (name.replace("note", "at"), b""), f"the {name} is not as it was")


def check_hoarder(store):
    """Requires what the hoarder leaves."""
    found = collections(store)
    require(store.current.generation >= HOARDERS_PUBLICATION_COUNT,
            f"the store was published {store.current.generation} times, not {HOARDERS_PUBLICATION_COUNT} and to make room")
    require(sorted(found) == [HOARD] + OTHER_HOARDS, "the collections are not the hoarder's")
    counts = [len(entries) for _, entries in sorted(found[HOARD].revisions.items())]
    require(counts == HOARD_ENTRY_COUNTS, f"the revisions of its collection have {counts} entries")

    # The first transaction's entries; the second's, which share one note; the fourth revision's first, changed
    # after the way back; and those of the last transaction of each collection, large values of a byte.
    for number in range(CHANGE_COUNT):
        require(note(store, found[HOARD].revisions[1][f"entry {number}"]) == number % NOTE_COUNT,
                "the first entries have other notes")

    for name in [HOARD] + OTHER_HOARDS:
        entries = found[name].revisions[found[name].revision]

        for number in range(CHANGE_COUNT):
            value = store.object_at(entries[f"entry {number}"], set())
            require(value.schema == "store.large", f"an entry of {name} is no large value")
            require(b"".join(store.pieces_of(value, set())) == bytes([number % 256]), f"{name} has other bytes")

    require(all(list(found[name].revisions) == [1] for name in OTHER_HOARDS), "a collection has more revisions")
    require(all(note(store, found[HOARD].revisions[2][f"entry {number}"]) == 0
                for number in range(CHANGE_COUNT, 2 * CHANGE_COUNT)), "the entries that share a note have others")
    require(note(store, found[HOARD].revisions[4]["entry 0"]) == 1, "the way back changed nothing")


def page(store, link):
    """The number of the revision that the churner's page `link` was made for."""
    stored = store.object_at(link, set())
    require((stored.schema, stored.version) == ("churner.page", 1), "a page is something else")
    revision, size, filling = struct.unpack(f"<QI{PAGE_SIZE}s", stored.payload)
    require(size == PAGE_SIZE and filling == bytes([revision % 256]) * PAGE_SIZE, "a page is filled with something else")
    return revision


def check_churner(store, rounds):
    """Requires what the churner leaves after `rounds` rounds."""
    found = collections(store)
    require(sorted(found) == [LEDGER, SCRATCH], "the collections are not the churner's")

    ledger, scratch = found[LEDGER], found[SCRATCH]
    require(ledger.keeps_history and ledger.revision == rounds * COMMITS_PER_ROUND,
            f"the ledger is at revision {ledger.revision}, not {rounds * COMMITS_PER_ROUND}")

    for revision, entries in ledger.revisions.items():
        require(list(entries) == ["page"] and page(store, entries["page"]) == revision,
                f"revision {revision} of the ledger has another page")

    require(not scratch.keeps_history and list(scratch.revisions) == [scratch.revision], "the scratch has a history")
    require(list(scratch.revisions[scratch.revision]) == ["page"], "the scratch has leaves left")
    page(store, scratch.revisions[scratch.revision]["page"])


def take(number, start, stop):
    """The bytes `start` to `stop` of the streamer's take `number`."""
    words = range(start // 8, (stop + 7) // 8)
    made = struct.pack(f"<{len(words)}Q", *((word * WORD_FACTOR + number) % 2**64 for word in words))
    return made[start - start // 8 * 8:][:stop - start]


def film(number, is_cut):
    """The bytes of the streamer's film `number`."""
    first = number * TAKES_PER_FILM

    if not is_cut:
        return take(first, 0, FILM_SIZE)

    return (take(first, 0, CHANGED.start) + take(first + 1, CHANGED.start, CHANGED.stop)
            + take(first, CHANGED.stop, KEPT_SIZE) + take(first + 2, KEPT_SIZE, KEPT_SIZE + ENDING_SIZE))


def check_streamer(store, rounds):
    """Requires what the streamer leaves after `rounds` rounds, one commit in each."""
    found = collections(store)
    require(list(found) == [FILMS] and found[FILMS].revision == rounds,
            f"the collections are not the streamer's, at revision {rounds}")

    for revision, entries in found[FILMS].revisions.items():
        number = (revision + 1) // 2
        is_cut = revision % 2 == 0
        expected = {} if is_cut else {"film": (number, False), "title": number}
        last_cut = number if is_cut else number - 1
        expected |= {"cut": (last_cut, True), "cut title": last_cut} if last_cut else {}
        require(set(entries) == set(expected), f"revision {revision} has other entries")

        for name, value in expected.items():
            stored = store.object_at(entries[name], set())

            if name.endswith("title"):
                require((stored.schema, stored.version) == ("streamer.title", 1)
                        and struct.unpack("<Q", stored.payload) == (value,), f"revision {revision}'s {name} differs")
            else:
                require(b"".join(store.pieces_of(stored, set())) == film(*value),
                        f"revision {revision}'s {name} has other bytes")


def check_replayer(store, path):
    """Requires the collections of every trace at the revisions that the replayer says in the log at `path`."""
    with open(path, encoding="utf-8", errors="replace") as file:
        left = {int(number): [int(text) for text in texts.split()] for number, texts in TRACE_LEFT.findall(file.read())}

    found = {name: collection.revision for name, collection in collections(store).items()}
    expected = {f"trace.{number}.{index}": revision for number, revisions in left.items()
                for index, revision in enumerate(revisions) if revision > 0}
    require(found.pop(TRACES, 0) == 1 and left, "the traces are not there as they were, or none was replayed")
    require(found == expected, f"the collections are at revisions {found}, and the replayer left them at {expected}")


def main(arguments):
    """Checks the store the arguments say, and returns the exit status."""
    if not (len(arguments) == 3 and arguments[0] in ("author", "old-author", "holed-author", "churner", "streamer")
            and arguments[2].isdecimal()
            or len(arguments) == 3 and arguments[0] == "replayer"
            or len(arguments) == 2 and arguments[0] == "hoarder"):
        print("usage: check-store.py author|old-author|holed-author <image> <boots> | hoarder <image> | "
              "churner|streamer <image> <rounds> | replayer <image> <serial log>",
              file=sys.stderr)
        return 2

    # The stores of the self-test kernels take the whole disk (`StorageLimitsDemonstration.firstBlock`).
    first = 0 if arguments[0] in ("hoarder", "churner", "streamer") else READER["FIRST_BLOCK"]

    try:
        with open(arguments[1], "rb") as file:
            store = READER["Store"](file, first, READER["blocks_after"](first, file))
            store.walk()

            if arguments[0] == "author":
                check_author(store, int(arguments[2]))
            elif arguments[0] == "old-author":
                check_old_author(store, int(arguments[2]))
            elif arguments[0] == "holed-author":
                check_holed_author(store, int(arguments[2]))
            elif arguments[0] == "churner":
                check_churner(store, int(arguments[2]))
            elif arguments[0] == "streamer":
                check_streamer(store, int(arguments[2]))
            elif arguments[0] == "replayer":
                check_replayer(store, arguments[2])
            else:
                check_hoarder(store)
    except (READER["StoreError"], struct.error, KeyError, ValueError) as error:
        print(f"STORE: {arguments[1]}: {error}")
        return 1

    print(f"STORE: {len(store.objects)} objects in {len(store.owners)} of {store.geometry.count} blocks, published "
          f"{store.current.generation} times, every one whole")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
