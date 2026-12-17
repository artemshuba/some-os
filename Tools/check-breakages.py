"""Breaks a copy of the tree in one place at a time, and checks that the tests notice.

Usage:
    python3 -I Tools/check-breakages.py <breakages> <work> [<name>...]

Run from the root of the tree. `<breakages>` is a directory of `<name>.txt` files, one breakage in each;
with names given, only those are tried. `<work>` is a directory this makes and keeps: the copy of the tree
in `tree/`, so that the next run builds only what changed, and what each step printed in `logs/`.

A breakage says what would go wrong, the file it changes, the `make` arguments that build what it breaks
and those that run the test that must fail, and a text that the failing test prints. Then it gives whole
lines of the file, and the lines that take their place, which may be none:

    why: A woken receiver never finds its message.
    file: Kernel/Support/Exchange/Example.swift
    build: build-host-tests
    test: test-host
    sign: Test aReceiverIsWoken() recorded an issue
    --- old
            waiter.wake()
    --- new

The intact copy must pass every test first, without printing a sign: otherwise nothing that fails later
says anything. Then each breakage has one of these ends:

    caught      the test failed, and printed the sign
    stale       the old lines are not in the file exactly once: the code has changed under the breakage
    not built   the broken copy does not build, so no test looked at it
    wrong sign  the test failed without the sign, or the runner had to stop it even if it printed the sign
    survived    the test passed

It prints a line for each, and exits 0 only when every one is caught. The working tree is only read, and
no file is deleted: when the tree has lost a file the copy still has, it says so and stops.
"""

import contextlib
import dataclasses
import fcntl
import os
import pathlib
import shlex
import shutil
import signal
import subprocess
import sys
import time

# The fields a breakage starts with, each on a line of its own, all needed.
FIELDS = ("why", "file", "build", "test", "sign")

# The lines that start a breakage's old lines and its new ones.
OLD_MARK = "--- old\n"
NEW_MARK = "--- new\n"

# How long one `make` may take. A boot has a limit of its own; a host test that loops has only this. The first
# build of the copy makes the concurrency runtime and the C library too, in a few minutes.
STEP_TIMEOUT_SECONDS = 900

# How much of a failed step is printed, in lines from its end. All of it is in the log.
SHOWN_LINE_COUNT = 15

# What the copy has that git does not list: the archives downloaded by hand, which the kernel's build reads. The
# copy links to the tree's.
DOWNLOADS = "artifacts/downloads"

# What an outer `make` hands down that would change the copy's: its flags, and where it builds.
OUTER_MAKE_VARIABLES = ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "MAKEOVERRIDES", "BUILD_DIR")

# How a breakage ends, as it is printed.
CAUGHT = "caught"
STALE = "stale"
NOT_BUILT = "not built"
WRONG_SIGN = "wrong sign"
SURVIVED = "survived"


class Refused(Exception):
    """Nothing can be said about any breakage, and why."""


@dataclasses.dataclass(frozen=True)
class Breakage:
    """One place to break, and how the tests must notice."""

    name: str
    why: str
    file: str
    build: str
    test: str
    sign: str
    old: str
    new: str


# MARK: - Reading


def read_breakage(path):
    """The breakage in the file at `path`; refuses one that is not written as the usage says."""
    head, old_mark, change = path.read_text().partition(OLD_MARK)
    old, new_mark, new = change.partition(NEW_MARK)

    if not old_mark or not new_mark or not old.strip():
        raise Refused(f"{path}: needs old lines after '{OLD_MARK.strip()}', then '{NEW_MARK.strip()}'")

    fields = {}

    for line in head.splitlines():
        key, colon, value = line.partition(":")

        if not colon or key not in FIELDS or key in fields or not value.strip():
            raise Refused(f"{path}: '{line}' is not one of its fields, once, with a value")

        fields[key] = value.strip()

    missing = [field for field in FIELDS if field not in fields]

    if missing:
        raise Refused(f"{path}: has no {', '.join(missing)}")

    if old == new:
        raise Refused(f"{path}: changes nothing")

    return Breakage(name=path.stem, old=old, new=new, **fields)


def read_breakages(directory, names):
    """The breakages of `directory`, by name, or those called `names` alone."""
    found = {path.stem: path for path in sorted(directory.glob("*.txt"))}
    unknown = [name for name in names if name not in found]

    if unknown:
        raise Refused(f"no breakage is called {', '.join(unknown)}; there are {', '.join(found)}")

    if not found:
        raise Refused(f"{directory} has no breakages")

    return [read_breakage(path) for name, path in found.items() if not names or name in names]


# MARK: - The copy


class Copy:
    """A copy of the tree that is broken and put back, and the steps that run in it."""

    def __init__(self, tree, work):
        self.tree = tree
        self.root = work / "tree"
        self.logs = work / "logs"
        self.manifest = work / "files.txt"
        self.sources = set()
        self.root.mkdir(parents=True, exist_ok=True)
        self.logs.mkdir(exist_ok=True)

    def update(self):
        """Makes the copy the tree as it is now, writing only what differs, so that only that is built again.

        What a run that was killed left broken differs too, and is put right here.
        """
        self.sources = self.files_of_tree()
        known = set(self.manifest.read_text().splitlines()) if self.manifest.exists() else set()
        gone = sorted(file for file in known - self.sources if (self.root / file).exists())

        if gone:
            raise Refused(
                f"the tree no longer has what the copy in {self.root} does: {', '.join(gone)}; "
                f"remove {self.root.parent} and run this again"
            )

        # Before the files, so that a run stopped among them leaves none unknown.
        self.manifest.write_text("".join(file + "\n" for file in sorted(known | self.sources)))

        for file in sorted(self.sources):
            self.copy(file)

        self.link_downloads()

    def files_of_tree(self):
        """Every file git tracks, or would, that is there."""
        command = ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
        listed = subprocess.run(command, cwd=self.tree, stdout=subprocess.PIPE, check=True).stdout.decode()
        return {file for file in listed.split("\0") if file and (self.tree / file).is_file()}

    def copy(self, file):
        """Copies `file`, unless the copy has the same bytes."""
        source, target = self.tree / file, self.root / file
        contents = source.read_bytes()

        if not target.exists() or target.read_bytes() != contents:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(contents)

        shutil.copymode(source, target)

    def link_downloads(self):
        """Lets the copy read the tree's downloaded archives."""
        source, link = self.tree / DOWNLOADS, self.root / DOWNLOADS

        if source.is_dir() and not link.is_symlink():
            link.parent.mkdir(parents=True, exist_ok=True)
            link.symlink_to(source.resolve(), target_is_directory=True)

    def occurrences(self, breakage):
        """Where the old lines start, including overlapping matches. Ignore files left by the build."""
        path = self.root / breakage.file

        if breakage.file not in self.sources or not path.is_file():
            return []

        lines = path.read_text().splitlines(keepends=True)
        old = breakage.old.splitlines(keepends=True)
        return [start for start in range(len(lines)) if lines[start:start + len(old)] == old]

    @contextlib.contextmanager
    def broken(self, breakage, start):
        """Breaks the copy for the body, and puts it back however the body ends."""
        path = self.root / breakage.file
        intact = path.read_bytes()
        lines = intact.decode().splitlines(keepends=True)
        ending = "\r\n" if lines[start].endswith("\r\n") else "\n"
        lines[start:start + len(breakage.old.splitlines())] = [breakage.new.replace("\n", ending)]

        try:
            path.write_bytes("".join(lines).encode())
            yield
        finally:
            path.write_bytes(intact)

    def make(self, arguments, log_name):
        """Returns whether make succeeded (None on timeout) and its output, kept in a log."""
        environment = {key: value for key, value in os.environ.items() if key not in OUTER_MAKE_VARIABLES}
        command = ["make", "--no-print-directory", *shlex.split(arguments)]
        log = self.logs / f"{log_name}.log"

        with log.open("w") as output:
            # A session of its own, so that what it started can be stopped with it.
            process = subprocess.Popen(
                command, cwd=self.root, env=environment, stdin=subprocess.DEVNULL, stdout=output,
                stderr=subprocess.STDOUT, start_new_session=True
            )

            try:
                succeeded = process.wait(timeout=STEP_TIMEOUT_SECONDS) == 0
            except subprocess.TimeoutExpired:
                succeeded = None
                output.write(f"\nstopped after {STEP_TIMEOUT_SECONDS} seconds\n")
            finally:
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait()

        return succeeded, log.read_text(errors="replace")


# MARK: - Trying


def check_intact(copy, breakages):
    """Refuses to go on unless the intact copy builds, passes every test used, and prints no sign."""
    steps = sorted({(breakage.build, breakage.test) for breakage in breakages})

    for number, (build, test) in enumerate(steps, 1):
        started = time.monotonic()

        for arguments, kind in ((build, "build"), (test, "test")):
            succeeded, output = copy.make(arguments, f"intact-{number}-{kind}")

            if not succeeded:
                raise Refused(f"the intact copy fails `make {arguments}`:\n{last_lines(output)}")

        for breakage in breakages:
            if breakage.test == test and breakage.sign in output:
                raise Refused(f"{breakage.name}: the intact copy prints its sign too, '{breakage.sign}'")

        print_line("intact", f"make {test}", started)


def verdict(copy, breakage):
    """How `breakage` ends, and what the step that decided it printed."""
    starts = copy.occurrences(breakage)

    if len(starts) != 1:
        return STALE, f"{breakage.file} has the old lines {len(starts)} times"

    with copy.broken(breakage, starts[0]):
        succeeded, output = copy.make(breakage.build, f"{breakage.name}-build")

        if not succeeded:
            return NOT_BUILT, output

        succeeded, output = copy.make(breakage.test, f"{breakage.name}-test")

    if succeeded:
        return SURVIVED, breakage.why

    if succeeded is None:
        return WRONG_SIGN, output

    return (CAUGHT if breakage.sign in output else WRONG_SIGN), output


def check(directory, work, names):
    """Tries the breakages, prints how each ends, and returns whether all were caught."""
    breakages = read_breakages(directory, names)
    work.mkdir(parents=True, exist_ok=True)

    with (work / "lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Refused(f"another run uses {work}") from None

        copy = Copy(pathlib.Path.cwd(), work.resolve())
        copy.update()
        check_intact(copy, breakages)
        caught_count = 0

        for breakage in breakages:
            started = time.monotonic()
            end, output = verdict(copy, breakage)
            print_line(end, breakage.name, started)

            if end == CAUGHT:
                caught_count += 1
            else:
                print(last_lines(output), flush=True)

    print(f"BREAKAGES: {caught_count} of {len(breakages)} caught")
    return caught_count == len(breakages)


# MARK: - Printing


def print_line(end, name, started):
    """Prints one line: how it ended, what it was, and the seconds since `started`."""
    print(f"BREAKAGES: {end:<10} {name} ({time.monotonic() - started:.0f} s)", flush=True)


def last_lines(output):
    """The end of `output`, indented."""
    return "\n".join("    " + line for line in output.splitlines()[-SHOWN_LINE_COUNT:])


def main():
    """Reads the arguments, and says in the exit status whether every breakage was caught."""
    if len(sys.argv) < 3:
        sys.exit(__doc__)

    # A termination ends like an interruption: through the code that stops the step and puts the file back.
    signal.signal(signal.SIGTERM, lambda number, frame: sys.exit(128 + number))

    try:
        succeeded = check(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3:])
    except Refused as refusal:
        sys.exit(f"BREAKAGES: {refusal}")
    except KeyboardInterrupt:
        sys.exit("BREAKAGES: interrupted")

    sys.exit(0 if succeeded else 1)


if __name__ == "__main__":
    main()
