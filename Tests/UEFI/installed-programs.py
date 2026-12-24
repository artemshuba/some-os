"""Run programs that no kernel carries from a data disk, through every refusal, on one kernel.

Usage: installed-programs.py <loader> <kernel> <folder>

The folder has the disks that `make test-installed-programs` writes with the host's tool:
one.img and two.img have a build of `stamp` each, and refused.img has the first build under several names, most of
them with something wrong. stamp-1.elf and stamp-2.elf are the builds.
"""
from pathlib import Path
import re
import runpy
import socket
import subprocess
import sys
import tempfile
import time

product = runpy.run_path("Tests/UEFI/product.py")
fixture = product["fixture"]
check = fixture["check"]
name = product["name"]
prompt = product["prompt"]
banner = product["banner"]

MEBIBYTE = 1 << 20
UNKNOWN = "Unknown command. Type help for commands."
INCOMPLETE = "not started: image is incomplete"
UNREADABLE = "not started: the data disk cannot be read"
STOPPED = f"{name}: data disk closed after 1 lives of the storage domain, all pages returned\n"

# What the makefile says of every program it installs.
WHAT = "Print its build number and words"

# The programs of refused.img, in the order of their names, and what `help` says after each one's description.
LISTED = [("damaged", "installed"), ("large", "installed"), ("missing", "installed"), ("short", "installed"),
          ("sink", "installed"), ("stamp", "installed"), ("version", "installed, hidden"), ("wrong", "installed")]

REFUSALS = {
    "missing": INCOMPLETE, "short": INCOMPLETE, "wrong": INCOMPLETE,
    "large": "not started: image is too large", "damaged": "not started: not an ELF file",
}

# More refusals of an image that was read whole than the programs domain has pages for: it has 272, and a build of
# `stamp` takes at least 9 of them.
ROUNDS = 32

# One byte a second: after the first request the disk does not answer for longer than any test runs.
STALLED_RATE = 1

# How much is typed before Ctrl+C while the disk does not answer: nothing, a turn's reading of the console less one
# byte and whole, all that may wait for an owner, and more than that. Each time a request is given up.
TYPED_AHEAD = (0, 127, 128, 4096, 5000)
CAPACITY = 4096
LOST = "Too much typed ahead. Lines were lost.\n"

# More commands pasted behind a launch than a turn reads, and fewer than may wait.
PASTED = 40


class Session:
    """A boot with its serial console and QEMU's monitor."""

    def __init__(self, vm, port):
        self.vm = vm
        self.port = port
        self.transcript = ""
        self.pending = ""
        self.port.settimeout(1)

    def until(self, marker, timeout=20):
        """What comes up to the marker and with it. The rest waits for the next call."""
        deadline = time.monotonic() + timeout
        while marker not in self.pending:
            check(time.monotonic() < deadline,
                  f"installed programs: waiting for {marker!r}: {self.transcript[-1500:]!r}")
            self.receive()
        end = self.pending.index(marker) + len(marker)
        reply, self.pending = self.pending[:end], self.pending[end:]
        return reply

    def receive(self):
        """Adds what the system writes within a second."""
        try:
            chunk = self.port.recv(8192)
        except socket.timeout:
            return
        check(chunk, f"serial ended: {self.transcript[-1500:]!r}")
        text = chunk.decode(errors="replace").replace("\r", "")
        self.transcript += text
        self.pending += text
        check("PANIC:" not in self.transcript, self.transcript[-1500:])

    def require_silence(self):
        """Requires that the system says nothing for a second, waiting for its disk."""
        self.receive()
        check(not self.pending, f"installed programs: a stalled disk held up nothing: {self.pending!r}")

    def interrupt(self):
        """Types Ctrl+C at a system that waits for its disk."""
        self.require_silence()
        self.port.sendall(b"\x03")

    def expect(self, command, response):
        self.port.sendall((command + "\r").encode())
        reply = self.until(prompt)
        wanted = f"{command}\n{response}\n{prompt}"
        check(reply == wanted, f"installed programs: {command}: {reply!r}, not {wanted!r}")

    def throttle(self, rate):
        """Lets the data disk move `rate` bytes a second; 0 for as many as it can."""
        self.vm.stdin.write(f"block_set_io_throttle data {rate} 0 0 0 0 0\n".encode())
        self.vm.stdin.flush()
        # The monitor does not say on the serial line that it is done.
        time.sleep(0.5)

    def shut_down(self):
        """Powers off, and returns what the system said on the way."""
        self.port.sendall(b"shutdown\r")
        self.port.settimeout(20)
        rest = self.pending
        while chunk := self.port.recv(8192):
            rest += chunk.decode(errors="replace").replace("\r", "")
        check("PANIC:" not in rest, rest)
        return rest


def boot(loader, kernel, data, converse):
    """Boots `kernel` with the disk `data`, if there is one, lets `converse` use the shell, and requires that the boot
    changed no disk. Returns the lines up to the first prompt and after `shutdown`."""
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        disks = [disk] + ([data] if data else [])
        before = [fixture["digest"](path) for path in disks]
        cmd = fixture["machine"](root, disk, 128, serial="unix:serial,server=on,wait=on", monitor="stdio",
                                 writable=True, resolution=None, data=data and data.resolve())
        with subprocess.Popen(cmd, cwd=root, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT) as vm:
            try:
                with product["connect"](vm, root / "serial") as port:
                    session = Session(vm, port)
                    start = session.until(prompt, 45)
                    converse(session)
                    end = session.shut_down()
                check(vm.wait(timeout=8) == 0, "QEMU failed")
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()
        check(before == [fixture["digest"](path) for path in disks], "installed programs: the boot changed a disk")
        return start, end


def run_build(number):
    def converse(session):
        session.expect("help", product["help_text"](
            (*product["shipped"], ("stamp", f"{WHAT} (installed)"))).rstrip("\n"))
        session.expect("stamp one two", f"stamp {number}: one two")
        session.expect("stamp", f"stamp {number}:")
        session.expect('stamp "a b"', f"stamp {number}: a b")
        session.expect("stamp | count", "1")

    return converse


def refuse(session):
    """Every refusal, each followed by a program that runs."""
    rows = [(program, f"{WHAT} ({note})") for program, note in LISTED]
    session.expect("help", product["help_text"]((*product["shipped"], *rows)).rstrip("\n"))

    for program, reason in REFUSALS.items():
        session.expect(program, f"{program}: {reason}")
        session.expect(f"stamp after {program}", f"stamp 1: after {program}")

    session.expect("absent", UNKNOWN)
    # A name the system ships is the system's, whatever the disk has under it.
    session.expect("version", banner)

    # All of a line's programs start, or none.
    session.expect("stamp a | count", "1")
    session.expect("version | sink b", "stamp 1: b")
    session.expect("stamp a | sink b | sink c | sink d", "stamp 1: d")
    session.expect("stamp a | stamp b", "stamp: Takes no input from a bar.")
    session.expect("stamp a | absent", f"absent: {UNKNOWN}")
    session.expect("version | wrong", f"wrong: {INCOMPLETE}")
    session.expect("wrong | sink a", f"wrong: {INCOMPLETE}")
    # Its bytes are the listed ones, and only the kernel sees that they are no program.
    session.expect("damaged | sink b | sink c", f"damaged: {REFUSALS['damaged']}")
    session.expect("damaged | count", f"damaged: {REFUSALS['damaged']}")
    session.expect("stamp after a damaged one", "stamp 1: after a damaged one")
    # The session says so without the image, which is broken too.
    session.expect("version | short", "short: Takes no input from a bar.")
    session.expect("stamp a | missing-too | count", f"missing-too: {UNKNOWN}")

    for _ in range(ROUNDS):
        # The first image is whole, and goes back with the second.
        session.expect("stamp a | wrong", f"wrong: {INCOMPLETE}")
    session.expect("stamp a | sink b | sink c | sink d", "stamp 1: d")

    # A command after the one that did not start is not run: it may have been meant as an answer.
    session.port.sendall(b"wrong\rversion\r")
    reply = session.until(prompt)
    check(reply == f"wrong\nwrong: {INCOMPLETE}\n{prompt}", repr(reply))
    session.expect("version", banner)


def stall(session):
    """The disk stops answering while the system runs, comes back, and is gone again when the system stops."""
    # Nothing was read of the list of programs yet. `help` waits for it after the system's own commands.
    session.throttle(STALLED_RATE)
    session.port.sendall(b"help\r")
    session.until(product["shipped"][-1][1] + "\n")
    session.port.sendall(b"a" * 2 * TYPED_AHEAD[2])
    session.interrupt()
    # Ctrl+C ends the list. At the prompt after it the line is empty, and there is nothing to throw away.
    reply = session.until(prompt)
    check(reply == f"shutdown  Power off\n{prompt}", f"installed programs: help on a stalled disk: {reply!r}")
    session.expect("version", banner)
    session.throttle(0)
    session.expect("stamp a", "stamp 1: a")
    session.throttle(STALLED_RATE)

    for size in TYPED_AHEAD:
        session.port.sendall(b"stamp b\r")
        session.until("stamp b\n")
        session.port.sendall(b"a" * size)
        if size > CAPACITY:
            session.until(LOST)
        session.interrupt()
        reply = session.until(prompt)
        check(reply == f"^C\n{prompt}", f"installed programs: a stalled disk, {size} bytes typed: {reply!r}")
        # The shell waits for no disk.
        session.expect("version", banner)

    # One of the questions given up is at the disk, and the others are all that may wait for it.
    session.expect("stamp b", f"stamp: {UNREADABLE}")
    session.expect("version", banner)
    session.throttle(0)
    recover(session)

    # What is typed behind a launch waits for it, and then runs in its order.
    session.throttle(STALLED_RATE)
    session.port.sendall(b"stamp c\r")
    session.until("stamp c\n")
    session.port.sendall(b"version\r" * PASTED)
    session.require_silence()
    session.throttle(0)
    reply = session.until(prompt)
    check(reply == f"stamp 1: c\n{prompt}", f"installed programs: a disk that came back: {reply!r}")
    for _ in range(PASTED):
        reply = session.until(prompt)
        check(reply == f"version\n{banner}\n{prompt}", f"installed programs: pasted behind a launch: {reply!r}")

    session.throttle(STALLED_RATE)
    session.port.sendall(b"stamp d\r")
    session.until("stamp d\n")
    session.interrupt()
    session.until(prompt)


def recover(session):
    """Starts a program once the disk has answered the questions nobody waits for any more."""
    deadline = time.monotonic() + 20
    while True:
        session.port.sendall(b"stamp c\r")
        reply = session.until(prompt)
        if reply == f"stamp c\nstamp 1: c\n{prompt}":
            return
        check(reply == f"stamp c\nstamp: {UNREADABLE}\n{prompt}" and time.monotonic() < deadline,
              f"installed programs: a disk that came back: {reply!r}")


def lack(session):
    session.expect("help", product["help_text"]().rstrip("\n"))
    session.expect("stamp one two", UNKNOWN)
    session.expect("version | stamp", f"stamp: {UNKNOWN}")


def main():
    loader, kernel, folder = map(Path, sys.argv[1:])
    digest = fixture["digest"](kernel)
    builds = [(folder / f"stamp-{number}.elf").read_bytes() for number in (1, 2)]
    check(builds[0] != builds[1], "the two builds of stamp are the same")
    check(all(build not in kernel.read_bytes() for build in builds), "the kernel carries stamp")

    for title, data, converse in (("the first build", "one.img", run_build(1)),
                                  ("the second build", "two.img", run_build(2)),
                                  ("refusals", "refused.img", refuse)):
        print(f"installed programs: {title}", flush=True)
        start, end = boot(loader, kernel, folder / data, converse)
        check(re.search(r"^Data disk: Store, \d+ MiB$", start, re.M), start[-1500:])
        check(end.count(STOPPED) == 1 and "timeout" not in end, f"installed programs: at shutdown: {end!r}")

    print("installed programs: a disk that stops answering", flush=True)
    _, end = boot(loader, kernel, folder / "one.img", stall)
    check("data disk timeout" in end and end.count(STOPPED) == 1, f"installed programs: at a forced stop: {end!r}")

    print("installed programs: no data disk", flush=True)
    start, end = boot(loader, kernel, None, lack)
    check("Data disk" not in start and "block at none" in start and "domain disk" not in start, start[-1500:])
    check("data disk" not in end, end)

    print("installed programs: a disk without a store", flush=True)
    with tempfile.TemporaryDirectory() as work:
        empty = Path(work) / "empty.img"
        with empty.open("wb") as file:
            file.truncate(4 * MEBIBYTE)
        start, _ = boot(loader, kernel, empty, lack)
    check("Data disk: No store" in start, start[-1500:])

    check(digest == fixture["digest"](kernel), "the kernel changed between the boots")
    print("installed programs: two builds ran on one kernel, and every refusal gave back what it took")


if __name__ == "__main__":
    main()
