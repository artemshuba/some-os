"""Publish the web site of Site/ in the running guest, or go back to an earlier revision.

Usage: publish-site.py [--port <port>] publish | rollback [<revision>] | state

The guest must run with a data disk that holds a store (`make run-uefi DATA_DISK=<image>`). It takes one request on
a connection and answers with one line. A change always names the revision it was made for, so it never undoes one
that somebody else made meanwhile.
"""
import argparse
import hashlib
from pathlib import Path
import runpy
import selectors
import socket
import sys
import time

TOOLS = Path(__file__).parent
HOST, PORT = "127.0.0.1", 8081

# How long the guest may say nothing: it may make room in its store meanwhile, or start again after a fault.
ANSWER_WAIT = 60

# How long to ask for the state when the answer to a change was lost, and between two questions.
STATE_WAIT = 30
STATE_PAUSE = 1

# How much is given to the socket at once.
CHUNK = 65536


class PublisherError(Exception):
    """What the guest refused, or why it was not reached."""


def ask(data, port=PORT, wait=ANSWER_WAIT):
    """Sends the request `data` and returns the guest's line; None when the connection ended without one.

    A guest that refuses says so before it has all of it, so this looks for the answer while it sends."""
    view, answer = memoryview(data), bytearray()
    try:
        with socket.create_connection((HOST, port), timeout=wait) as stream, selectors.DefaultSelector() as ready:
            stream.setblocking(False)
            ready.register(stream, selectors.EVENT_READ | selectors.EVENT_WRITE)
            while True:
                events = ready.select(wait)
                if not events:
                    return None
                if events[0][1] & selectors.EVENT_READ:
                    chunk = stream.recv(CHUNK)
                    answer.extend(chunk)
                    if not chunk or b"\n" in answer:
                        break
                elif view:
                    view = view[stream.send(view[:CHUNK]):]
                if not view and events[0][1] & selectors.EVENT_WRITE:
                    stream.shutdown(socket.SHUT_WR)
                    ready.modify(stream, selectors.EVENT_READ)
    except ConnectionRefusedError as error:
        raise PublisherError(f"nothing listens on port {port}: is the guest running with a data disk?") from error
    except OSError:
        # The connection broke, perhaps after the change was made.
        return None
    line, separator, _ = bytes(answer).partition(b"\n")
    return line.decode("ascii", "replace") if separator else None


def number_in(line, word):
    """The revision after `word` at the start of `line`; None when the line says something else."""
    words = (line or "").split(" ")
    return int(words[1]) if words[0] == word and len(words) > 1 and words[1].isdigit() else None


def state(port=PORT):
    """The revision the site is at, 0 before the first, and the SHA-256 of its list of files; None in place of that
    when the guest cannot read it."""
    line = ask(FORMAT["state"](), port)
    revision = number_in(line, "current")
    if revision is None:
        raise PublisherError(line or "the guest did not answer")
    words = line.split(" ")
    return revision, words[2] if len(words) > 2 and words[2] != "unreadable" else None


def settled_state(port):
    """``state()`` once the guest gives it again."""
    end = time.monotonic() + STATE_WAIT
    while True:
        try:
            return state(port)
        except PublisherError:
            if time.monotonic() > end:
                raise PublisherError("the answer was lost, and the guest does not say what became of it") from None
            time.sleep(STATE_PAUSE)


def change(request, base, port, listed=None):
    """Sends `request`, made for the revision `base`, and returns the number of the revision it became. When the answer
    is lost, only the SHA-256 `listed` of its list of files tells it from a change that somebody else made."""
    line = ask(request, port)
    if (revision := number_in(line, "published")) is not None:
        return revision
    if line is not None and number_in(line, "unknown") is None:
        raise PublisherError(line)
    revision, served = settled_state(port)
    if revision == base:
        raise PublisherError("the change was interrupted, and nothing was published")
    # The guest makes one change from `base`, and refuses any other: this one, or somebody else's.
    if listed is None or (revision, served) != (base + 1, listed):
        raise PublisherError(f"the answer was lost: the site is at revision {revision} now, and it is not known "
                             "whether this change was made. Look at the site before you try again")
    return revision


def publish(files, port=PORT):
    """Makes `files` the site. Returns its revision, and whether it is a new one."""
    base, served = state(port)
    listed = hashlib.sha256(FORMAT["file_list"](files)).hexdigest()
    if served == listed:
        return base, False
    return change(FORMAT["publication"](files, expected=base), base, port, listed), True


def roll_back(target=None, port=PORT):
    """Makes the site of the revision `target`, or of the one before the newest, the next revision."""
    base, _ = state(port)
    return change(FORMAT["rollback"](target, expected=base), base, port)


def revision_number(text):
    """The number of a revision that somebody typed: from 1 up to the one that stands for none in a request."""
    if not text.isdecimal() or not 0 < int(text) < FORMAT["NO_REVISION"]:
        raise argparse.ArgumentTypeError(f"no revision has the number {text}")
    return int(text)


FORMAT = runpy.run_path(str(TOOLS / "site-format.py"))


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", type=int, default=PORT, help="the host's loopback port of the guest's publisher")
    actions = parser.add_subparsers(dest="action", required=True)
    actions.add_parser("publish", help="send the pages of Site/")
    back = actions.add_parser("rollback", help="go back to an earlier revision")
    back.add_argument("revision", type=revision_number, nargs="?", help="the one before the newest when none is given")
    actions.add_parser("state", help="say which revision the site is at")
    args = parser.parse_args()
    try:
        if args.action == "publish":
            files = runpy.run_path(str(TOOLS / "site-content.py"))["published"]()
            revision, is_new = publish(files, args.port)
            size = sum(len(data) for _, _, data in files)
            print(f"revision {revision}: {len(files)} files, {size} bytes" if is_new
                  else f"revision {revision} has these files already")
        elif args.action == "rollback":
            print(f"revision {roll_back(args.revision, args.port)}: an earlier site again")
        else:
            revision, listed = state(args.port)
            print("nothing was published yet" if revision == 0 else f"revision {revision}, "
                  + (f"files {listed}" if listed else "whose list of files cannot be read"))
    except PublisherError as error:
        sys.exit(f"publish-site: {error}")


if __name__ == "__main__":
    main()
