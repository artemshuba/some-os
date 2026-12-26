"""Break the domains around a publication, leave slow clients to it, and cut the power, on one data disk.

Usage: site-faults.py <loader> <kernel> <folder of store images>

The kernel is the site's test build. Its storage domain faults once while a client reads, then in the first commit
of each of the next three lives; its publisher faults when a publication has a file with the path that asks for it.
After each, the site is the one before or the new one, whole, and what the tool says of it is true.
"""
import concurrent.futures
import contextlib
import os
from pathlib import Path
import runpy
import signal
import socket
import struct
import sys
import tempfile
import time

helpers = runpy.run_path("Tests/UEFI/site-publisher.py")
tool, writer = helpers["tool"], helpers["writer"]
check, page, film, refused = (helpers[name] for name in ("check", "page", "film", "refused"))
check_served, transfer, request = (helpers[name] for name in ("check_served", "transfer", "request"))
publish, state, HOST, FILM = (helpers[name] for name in ("publish", "state", "HOST", "FILM"))
site_test = helpers["helpers"]["helpers"]
served_again, free_port = site_test["served_again"], site_test["free_port"]
MEBIBYTE, BINARY = helpers["MEBIBYTE"], helpers["BINARY"]

INTERRUPTED = "the change was interrupted, and nothing was published"

# How long a revision may be read once another took its place, how long a write under way may last beyond that
# (`RevisionShelf`, `SiteSession`), and what this test grants the host.
RETIREMENT, LAST_WRITE, MARGIN = 30, 10, 8

# A published file whose response may take 10 seconds in the test build (`SiteSession.hurriedPace`), and how many
# bytes a second a slow client reads. A slower one would not take a page in the time for one write: the host has room
# for up to a mebibyte on the way, and takes more only when much of that is gone.
HURRIED, RATE = "/test/hurried.bin", 65_536

# How long the publisher waits for a silent client, and for a small publication in all (`PublicationInput`).
SILENCE, TRANSFER = 10, 30

# How many clients leave at once, as many as the server has places, and how often.
PLACES, DEPARTURES = 8, 3

# How soon an update must be seen when nobody reads the revision before.
SEEN = 5


def reset(stream):
    """Closes `stream` so that its peer is told at once, whatever is still under way."""
    stream.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
    stream.close()


# MARK: - Faults


def check_reading_fault(port, publisher):
    """The storage domain faults while clients read: none gets other bytes, and the site comes back."""
    files = page("one", film(1))
    check(publish(files, publisher) == (1, True), "the first publication")
    cut = 0
    while not cut:
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            for status, _, content in pool.map(lambda _: transfer(port, FILM), range(4)):
                check(status in (200, 503, None), f"{FILM}: {status}")
                if status == 200:
                    check(files[1][2].startswith(content), f"{FILM}: other bytes than the file's")
                    cut += len(content) < len(files[1][2])
    served_again(port, "storage domain")
    check_served(port, files, "after the fault while reading")
    return files


def check_commit_faults(port, publisher, files):
    """The storage domain faults in a commit: the tool finds out whether it was done, and says so."""
    refused(lambda: publish(page("lost"), publisher), INTERRUPTED, "a fault before the superblock")
    served_again(port, "storage domain before the superblock")
    check_served(port, files, "after a fault before the superblock")
    check(state(publisher)[0] == 1, "a commit without a superblock is a revision")
    for number, moment in ((2, "the superblock on its way"), (3, "the commit done")):
        files = page(f"after {moment}", film(number, MEBIBYTE))
        check(publish(files, publisher) == (number, True), f"with {moment} the tool found no revision {number}")
        served_again(port, f"storage domain with {moment}")
        check_served(port, files, f"after a fault with {moment}")
    print("site faults: a commit that the storage domain broke is whole or was never there", flush=True)
    return files


def check_publisher_faults(port, publisher, files):
    asking = page("asks before", ("/test/fault-before-commit", BINARY, b"x"))
    refused(lambda: publish(asking, publisher), INTERRUPTED, "a fault of the publisher before its commit")
    check_served(port, files, "after a fault of the publisher before its commit")
    files = page("asks after", ("/test/fault-after-commit", BINARY, b"x"))
    check(publish(files, publisher) == (4, True), "the tool found no revision after a fault of the publisher")
    check_served(port, files, "after a fault of the publisher after its commit")
    print("site faults: a publisher that faulted published all or nothing", flush=True)
    return files


def check_network_fault(port, publisher, files):
    """The network driver faults in the middle of a transfer."""
    whole = writer["publication"](page("half", film(9)), expected=4)
    with socket.create_connection((HOST, publisher), timeout=10) as stream:
        stream.sendall(whole[:len(whole) // 2])
        with contextlib.suppress(OSError, RuntimeError, ValueError):
            site_test["exchange"](port, [request("GET", "/test/fault-link")], timeout=site_test["FAULT_WAIT"])
        with contextlib.suppress(OSError):
            stream.sendall(whole[len(whole) // 2:])
            stream.shutdown(socket.SHUT_WR)
            check(not stream.recv(100).startswith(b"published"), "published through a fault of the driver")
    served_again(port, "network driver")
    check(tool["settled_state"](publisher)[0] == 4, "a transfer that the driver broke is a revision")
    check_served(port, files, "after a fault of the driver")
    print("site faults: a transfer that the network driver broke is not seen", flush=True)
    return files


def check_space_retry(port, publisher, _):
    """Keep the first run and retry the second in the same transaction after a temporary refusal."""
    files = page("retry", ("/test/wait-for-room", BINARY, film(17, 100_000)[2]))
    check(publish(files, publisher) == (5, True), "the retried write did not publish revision 5")
    check_served(port, files, "after a temporary refusal for lack of space")
    return files


# MARK: - Slow clients


def read_slowly(port, path, whole):
    """Reads `path` at `RATE` until the connection ends, which must be before all of `whole` came."""
    got, started = bytearray(), time.monotonic()
    with socket.socket() as stream:
        # A small buffer: the host's kernel and QEMU take enough of the file on their own.
        stream.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
        stream.settimeout(60)
        stream.connect((HOST, port))
        stream.sendall(request("GET", path))
        with contextlib.suppress(ConnectionError):
            while chunk := stream.recv(4096):
                got.extend(chunk)
                time.sleep(max(0, started + len(got) / RATE - time.monotonic()))
    head, _, content = bytes(got).partition(b"\r\n\r\n")
    check(head.startswith(b"HTTP/1.1 200"), f"{path} read slowly: {head[:60]!r}")
    check(whole.startswith(content) and len(content) < len(whole),
          f"{path} read slowly: {len(content)} of {len(whole)} bytes, or other ones")
    return len(content)


def check_slow_publishers(publisher):
    """One client sends nothing, and one a byte now and then: each loses its place in time."""
    whole = writer["publication"](page("slow"))
    for name, limit, pause in (("silent", SILENCE, None), ("slow", TRANSFER, 2)):
        with socket.create_connection((HOST, publisher), timeout=limit + MARGIN) as stream:
            # The list is there, so that the publisher works for this client alone.
            sent = len(whole) - 60
            stream.sendall(whole[:sent])
            started, line = time.monotonic(), b""
            stream.settimeout(pause or limit + MARGIN)
            while not line and time.monotonic() - started < limit + MARGIN:
                try:
                    line = stream.recv(100)
                except TimeoutError:
                    stream.sendall(whole[sent:sent + 1])
                    sent += 1
            took = time.monotonic() - started
            check(line == b"refused: too slow\n", f"a {name} publisher after {took:.1f} s: {line!r}")
            check(limit - 1 <= took <= limit + MARGIN, f"a {name} publisher after {took:.1f} s, not {limit}")


def check_slow_clients(port, publisher, _):
    """Slow readers of two revisions while the site is updated twice, and slow publishers."""
    first = page("slow one", film(31, 6 * MEBIBYTE))
    second = page("slow two", (HURRIED, BINARY, film(32)[2]))
    third = page("slow three")
    publish(first, publisher)
    check_served(port, first[:1], "the revision that a slow client reads")
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        oldest = pool.submit(read_slowly, port, FILM, first[1][2])
        time.sleep(1)
        publish(second, publisher)
        check_served(port, second[:1], "an update while a slow client reads")
        retired = time.monotonic()
        hurried = pool.submit(read_slowly, port, HURRIED, second[1][2])
        time.sleep(1)
        publish(third, publisher)
        publishers = pool.submit(check_slow_publishers, publisher)
        while (index := transfer(port, "/")[2]) != third[0][2]:
            check(index == second[0][2], f"neither the revision in place nor the next: {index!r}")
            check(time.monotonic() - retired < RETIREMENT + LAST_WRITE + MARGIN,
                  "a slow client keeps the next revision from being served")
            time.sleep(0.5)
        opened = time.monotonic() - retired
        check(opened > RETIREMENT - 1, f"a revision was taken from its reader after {opened:.1f} s")
        counts = oldest.result(), hurried.result()
        publishers.result()
    check_served(port, third, "after the slow clients")
    print(f"site faults: a slow client gave its revision up after {opened:.1f} s and {counts[0]} bytes, another its "
          f"connection after {counts[1]}, and slow publishers their place", flush=True)
    return third


def check_file_start(stream, wave, client):
    """The next reader must get a file, even when the previous group left without finishing."""
    prefix = b"HTTP/1.1 200"
    first = bytearray()
    when = f"after {PLACES} clients left at once" if wave else "before any clients left"
    reader = f"{when}: group {wave + 1}, file {client + 1}"
    while len(first) < len(prefix):
        try:
            chunk = stream.recv(4096)
        except ConnectionResetError as error:
            raise RuntimeError(f"{reader} reset after {bytes(first)!r}") from error
        if not chunk:
            break
        first.extend(chunk)
    check(first.startswith(prefix), f"{reader} started with {bytes(first[:60])!r}")


def check_departures(port, publisher, _):
    """As many clients as there are places leave at the same moment, again and again; others then find all of them,
    and each update is seen at once."""
    files = page("left", film(40))
    publish(files, publisher)
    for wave in range(DEPARTURES):
        with contextlib.ExitStack() as streams:
            for client in range(PLACES):
                stream = socket.create_connection((HOST, port), timeout=60)
                streams.callback(reset, stream)
                stream.sendall(request("GET", FILM))
                check_file_start(stream, wave, client)
        with concurrent.futures.ThreadPoolExecutor(PLACES) as pool:
            found = [status for status, _, _ in pool.map(lambda _: transfer(port, "/"), range(PLACES))]
        check(found == [200] * PLACES, f"after {PLACES} clients left at once: {found}")
    for number in range(3):
        files = page(f"seen {number}", film(41 + number, 100_000))
        started = time.monotonic()
        publish(files, publisher)
        check(transfer(port, "/")[2] == files[0][2], "an update is not seen after clients left")
        check(time.monotonic() - started < SEEN, "an update took long after clients left")
    print(f"site faults: {PLACES * DEPARTURES} clients left, {PLACES} at a time, and hold nothing", flush=True)
    return files


# MARK: - Power


def lose_power(loader, kernel, data, visit):
    """Boots, has `visit` use the machine, and ends it in the middle of a publication."""
    port, publisher = free_port(), free_port()
    with helpers["machine"](loader, kernel, data, port, publisher) as (vm, console):
        serial = site_test["Serial"](console)
        serial.until(site_test["prompt"], "boot", 45)
        served_again(port, "first answer")
        files = visit(port, publisher)
        number = state(publisher)[0]
        whole = writer["publication"](page("cut off", film(50)), expected=number)
        with socket.create_connection((HOST, publisher), timeout=10) as stream:
            stream.sendall(whole[:-MEBIBYTE])
            os.kill(vm.pid, signal.SIGKILL)
            vm.wait()
    return number, files


def main():
    loader, kernel, images = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory() as work:
        data = Path(work) / "vacant.img"
        data.write_bytes((images / "vacant.img").read_bytes()[helpers["helpers"]["STORE_OFFSET"]:])
        last = []

        def faults(port, publisher):
            files = check_reading_fault(port, publisher)
            # The storage domain's life after its last fault stays, for all that comes then.
            for step in (check_commit_faults, check_publisher_faults, check_network_fault, check_space_retry,
                         check_slow_clients, check_departures):
                files = step(port, publisher, files)
            last.append((state(publisher), files))

        def restarted(port, publisher):
            before, files = last[-1]
            check(state(publisher) == before, "another revision after the faults and a restart")
            check_served(port, files, "after the faults and a restart")
            return files

        def after_power(port, publisher):
            check(state(publisher)[0] == number, "another revision after the power was cut")
            check_served(port, files, "after the power was cut")
            check(publish(page("again"), publisher) == (number + 1, True), "no publication after the power was cut")
            check_served(port, page("again"), "a publication after the power was cut")

        helpers["boot"](loader, kernel, data, faults, lives=(5, 1, 3, 2))
        number, files = lose_power(loader, kernel, data, restarted)
        helpers["boot"](loader, kernel, data, after_power)
        print("site faults: the same revision after the power was cut in the middle of a publication", flush=True)
    print("EFI site faults PASS")


if __name__ == "__main__":
    main()
