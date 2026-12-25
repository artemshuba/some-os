"""Serve the web site and start installed programs from one data disk, and require both back at the end.

Usage: shared-disk.py <loader> <kernel> <the site's test kernel> <folder of disks>

The folder has the disks that `make test-shared-disk` writes: site.img with a published site and vacant.img without
one, both with the program `stamp`. Four boots share the storage domain between the web server, the publisher and
the programs domain: under load and with an update, without a network, through faults of the storage domain, and with a
disk that stops answering.
"""
import concurrent.futures
import contextlib
from pathlib import Path
import runpy
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

faults = runpy.run_path("Tests/UEFI/site-faults.py")
publisher_test = faults["helpers"]
product, check, publications = (publisher_test[name] for name in ("product", "check", "publications"))
transfer, request, page, film = (publisher_test[name] for name in ("transfer", "request", "page", "film"))
served_again, free_port, Serial = (faults["site_test"][name] for name in ("served_again", "free_port", "Serial"))
prompt, HOST, FILM = product["prompt"], publisher_test["HOST"], publisher_test["FILM"]

# How many clients read the large file while programs start, how many responses they get in all, and how many programs
# start at least.
READERS, RESPONSES, LAUNCHES = 4, 12, 12

# How long a program may take to start beside them.
LAUNCH_WAIT = 30

# One byte a second: after the first request the disk does not answer for longer than any test runs.
STALLED_RATE = 1

# How long the system waits in all for a disk that does not answer (`DataDisk.limitTicks`), and what this test grants
# the host for the rest of the stop.
DISK_WAIT, MARGIN = 3, 4

TIMEOUT = "data disk timeout\n"


class Machine:
    """A running guest: QEMU with its monitor, the serial console, and the host's ports for the site."""

    def __init__(self, vm, console, port, publisher):
        self.vm, self.console, self.port, self.publisher = vm, console, port, publisher
        self.serial = Serial(console)
        self.log = self.serial.until(prompt, "boot", 45)

    def launch(self, words):
        """Runs `stamp` with `words`, requires what it prints, and returns how long it took."""
        started = time.monotonic()
        self.console.sendall(f"stamp {words}\r".encode())
        reply = self.serial.until(prompt, f"stamp {words}", LAUNCH_WAIT)
        check(reply == f"stamp {words}\nstamp 1: {words}\n{prompt}", f"stamp {words}: {reply!r}")
        return time.monotonic() - started

    def stall(self):
        """Has the data disk answer no more."""
        self.vm.stdin.write(f"block_set_io_throttle data {STALLED_RATE} 0 0 0 0 0\n".encode())
        self.vm.stdin.flush()
        # The monitor does not say on the serial line that it is done.
        time.sleep(0.5)

    def shut_down(self, lives, network=True):
        """Powers off with everything back, after `lives` of the storage domain. Returns what the system said."""
        self.console.sendall(b"shutdown\r")
        last = "network stopped" if network else "data disk closed"
        end = self.serial.until(last, "shutdown", 20) + self.serial.until("\n", "shutdown line")
        closed = f"data disk closed after {lives} lives of the storage domain, all pages returned\n"
        check(closed in end and end.endswith("all pages returned\n"), f"shared disk: at shutdown: {end[-900:]!r}")
        check(self.vm.wait(timeout=8) == 0, "power-off failed")
        return end


@contextlib.contextmanager
def machine(loader, kernel, data, network=True):
    """Boots `kernel` with the disk `data`, to the first prompt."""
    port, publisher = (free_port(), free_port()) if network else (None, None)
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        cmd = product["fixture"]["machine"](root, disk, 256, serial="unix:serial,server=on,wait=on", monitor="stdio",
                                           site_port=port, publisher_port=publisher, data=data)
        with subprocess.Popen(cmd, cwd=root, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL) as vm:
            try:
                with product["connect"](vm, root / "serial") as console:
                    yield Machine(vm, console, port, publisher)
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()


@contextlib.contextmanager
def open_response(port):
    """A client in the middle of the large file, which reads no further."""
    with socket.create_connection((HOST, port), timeout=60) as stream:
        stream.sendall(request("GET", FILM))
        check(stream.recv(4096).startswith(b"HTTP/1.1 200"), "no large file to read")
        yield stream


def check_store(data):
    """Reads the store with the host's own reader, which shares no code with the guest's."""
    reader = subprocess.run([sys.executable, "-I", "Tools/read-store.py", data, "0"], stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    check(reader.returncode == 0, f"the store on the disk: {reader.stdout[-900:]}")


def check_overlap(commands, spans):
    """A complete command, from send to prompt, must fit between two reads of one response."""
    check(any(start < sent < returned < end for sent, returned in commands for start, end in spans),
          "no program started and finished while a response was under way")


def check_together(loader, kernel, data):
    """Programs start while clients read a large file and the site is updated. The stop takes a response with it."""
    films = [dict((path, content) for path, _, content in publications["second"]())[FILM], film(2)[2]]
    halt = threading.Event()
    # Exclude connection setup, waiting for EOF and validation of the file.
    spans = []

    def read(port):
        """Reads the file again and again until told to stop."""
        while not halt.is_set():
            arrivals = []
            status, fields, content = transfer(port, FILM, arrivals=arrivals)
            check(status == 200 and content in films,
                  f"{FILM} beside programs: {status}, {len(content)} bytes, {fields.get('Failure')}")
            spans.append((arrivals[0], arrivals[-1]))

    with machine(loader, kernel, data) as guest:
        check("publisher on port 8081\n" in guest.log, guest.log[-1500:])
        served_again(guest.port, "first answer")
        idle = guest.launch("idle")
        commands, took = [], []

        with concurrent.futures.ThreadPoolExecutor(READERS) as pool:
            readers = [pool.submit(read, guest.port) for _ in range(READERS)]
            try:
                # A reader that ended found something wrong, which its result says below.
                while not any(reader.done() for reader in readers) and (
                        len(took) < LAUNCHES or len(spans) < RESPONSES):
                    sent = time.monotonic()
                    took.append(guest.launch(f"beside {len(took)}"))
                    commands.append((sent, time.monotonic()))
                    if len(took) == LAUNCHES // 2:
                        check(faults["publish"](page("new", film(2)), guest.publisher)[1], "no update beside programs")
            finally:
                halt.set()
            for reader in readers:
                reader.result()

        check_overlap(commands, spans)
        check(transfer(guest.port, "/")[2] == page("new")[0][2], "the update is not served")
        guest.launch("after the update")
        print(f"shared disk: {len(took)} programs started beside {len(spans)} responses and an update, in "
              f"{max(took):.2f} s at most, {idle:.2f} s alone", flush=True)

        with open_response(guest.port):
            end = guest.shut_down(1)
        check(TIMEOUT not in end, f"shared disk: the stop waited for the disk: {end[-900:]!r}")
    check_store(data)


def check_without_network(loader, kernel, data):
    with machine(loader, kernel, data, network=False) as guest:
        check("Data disk: Store" in guest.log and "network online" not in guest.log, guest.log[-1500:])
        guest.launch("alone")
        reply = guest.serial.command("help", "help")
        check("(installed)" in reply, f"shared disk: help without a network: {reply!r}")
        end = guest.shut_down(1, network=False)
        check(TIMEOUT not in end, f"shared disk: the stop without a network waited: {end[-900:]!r}")
    print("shared disk: programs run without a network", flush=True)


def check_storage_faults(loader, kernel, data):
    """The storage domain faults under a client, and in three commits while nobody asks for a program."""
    with machine(loader, kernel, data) as guest:
        served_again(guest.port, "first answer")
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            reading = pool.submit(faults["check_reading_fault"], guest.port, guest.publisher)
            count = 0
            while not reading.done():
                guest.launch(f"fault {count}")
                count += 1
            files = reading.result()

        faults["check_commit_faults"](guest.port, guest.publisher, files)
        # More lives came than the kernel keeps rights for, for a domain that takes none.
        guest.launch("in the fifth life")
        guest.shut_down(5)
    print(f"shared disk: {count} programs started around a fault of the storage domain, and one after four", flush=True)
    check_store(data)


def check_stalled(loader, kernel, data):
    """The disk stops answering a client and a program, and the system stops in the time for one of them."""
    with machine(loader, kernel, data) as guest:
        served_again(guest.port, "first answer")
        guest.launch("before")
        guest.stall()
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            reading = pool.submit(transfer, guest.port, FILM)
            guest.console.sendall(b"stamp never\r")
            guest.serial.until("stamp never\r\n", "a launch on a stalled disk")
            time.sleep(1)
            guest.console.sendall(b"\x03")
            guest.serial.until(prompt, "a launch given up")
            started = time.monotonic()
            end = guest.shut_down(1)
            took = time.monotonic() - started
            check(len(reading.result()[2]) < publications["FILM_BYTES"], "a stalled disk gave a whole file")
        check(end.count(TIMEOUT) == 1, f"shared disk: a stalled disk at the stop: {end[-900:]!r}")
        check(took < DISK_WAIT + MARGIN, f"shared disk: the stop took {took:.1f} s with a stalled disk")
    print(f"shared disk: stopped {took:.1f} s after a disk that does not answer", flush=True)


def main():
    loader, kernel, site_kernel, images = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory() as work:
        def disk(name):
            return Path(shutil.copy(images / f"{name}.img", work))

        site = disk("site")
        check_together(loader, kernel, site)
        check_without_network(loader, kernel, site)
        check_stalled(loader, kernel, site)
        check_storage_faults(loader, site_kernel, disk("vacant"))
    print("EFI shared disk PASS")


if __name__ == "__main__":
    main()
