"""How a site is sent to the publisher in the guest: the bytes `Protocols/SiteFormat` reads.

`publication()` makes a new revision of files, `rollback()` goes back to an earlier one, and `state()` asks
which one is served. Each returns the bytes of the whole request.

Tests/LibraryTests/SiteFormat/Fixtures/publication.txt pins the format for this writer and for the guest's
reader. Change the magic with anything else here.
"""
import hashlib
import struct

# The head: the magic, the action, the number of files, the bytes of their list, the revision the site must
# be at and the one to go back to. Little-endian, without padding.
HEAD = struct.Struct("<8sBHIQQ")
MAGIC = b"SITEPUB1"
PUBLISH, ROLL_BACK, STATE = 1, 2, 3

# What stands where a revision is not given.
NO_REVISION = (1 << 64) - 1

# A file of the list, before its path and its type: their lengths, its own and its SHA-256.
FILE = struct.Struct("<HBQ32s")

# What the path of a versioned file starts with, and the digits of its digest that follow.
VERSION_PREFIX = "/v/"
VERSION_DIGITS = 16


def versioned(path, data):
    """The path of `data` that names its version: `/site.css` is at `/v/<digest>/site.css`."""
    return f"{VERSION_PREFIX}{hashlib.sha256(data).hexdigest()[:VERSION_DIGITS]}{path}"


def file_list(files):
    """The list of `files`, each a path, a media type and its bytes. Its SHA-256 names the publication."""
    return b"".join(
        FILE.pack(len(path), len(kind), len(data), hashlib.sha256(data).digest()) + path + kind
        for path, kind, data in ((path.encode("ascii"), kind.encode("ascii"), data) for path, kind, data in files))


def revision(number):
    """What stands for the revision `number` in a request, or for none when it is None."""
    if number is None:
        return NO_REVISION
    if not 0 <= number < NO_REVISION:
        raise ValueError(f"no revision has the number {number}")
    return number


def publication(files, expected=None):
    """Makes `files` the next revision, if the site is at `expected` when that is given."""
    listed = file_list(files)
    head = HEAD.pack(MAGIC, PUBLISH, len(files), len(listed), revision(expected), NO_REVISION)
    return head + listed + b"".join(data for _, _, data in files)


def rollback(target=None, expected=None):
    """Goes back to `target`, or to the revision before the newest."""
    return HEAD.pack(MAGIC, ROLL_BACK, 0, 0, revision(expected), revision(target))


def state():
    return HEAD.pack(MAGIC, STATE, 0, 0, NO_REVISION, NO_REVISION)
