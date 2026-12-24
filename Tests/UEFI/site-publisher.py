"""Publish sites to the running product over the network, go back to earlier ones, and check what clients then get.

Usage: site-publisher.py <loader> <kernel> <folder of store images>

The kernel is the one that ships. Its publisher takes sites from `Tools/publish-site.py`, whose functions this
calls, and requests that a broken or hostile client could send instead. Clients read a large file while it changes
three times: each must get one version of it, whole. The machine then starts again with the same disk.
"""
import concurrent.futures
import contextlib
import os
from pathlib import Path
import random
import runpy
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

helpers = runpy.run_path("Tests/UEFI/site-publication.py")
tool = runpy.run_path("Tools/publish-site.py")
writer = runpy.run_path("Tools/site-format.py")
publications = helpers["publications"]
product, check = helpers["product"], helpers["check"]
transfer, exchange, request = helpers["transfer"], helpers["exchange"], helpers["request"]
served_again, status_of, HOST = helpers["served_again"], helpers["status_of"], helpers["HOST"]
PublisherError, publish, roll_back, state = (tool[name] for name in ("PublisherError", "publish", "roll_back", "state"))

FILM, ENDED = helpers["FILM"], helpers["ENDED"]
BINARY = "application/octet-stream"

# The most files of one publication, and what their list may take (`PublishedList`).
MOST_FILES, MOST_LIST = 170, 32_000

# What a file of the list takes in a manifest beside its path and type (`SiteFile.fixedByteCount`).
FIXED = 53

# How many requests are timed.
REQUESTS = 200
MEBIBYTE = 1024 * 1024

# The file of each site in the small store, and how many of them follow each other. The store holds on to the newest
# revision and the one before while the next comes. Three such sites fit; a fourth has to wait for the oldest to go.
CROWDED_BYTES, CROWDED = 500_000, 10

# How soon a client that left must have made way for the next: before its silence would run out.
LEAVE_WAIT = 5

# How many clients read the large file while it changes, and how often it does.
READERS, UPDATES = 6, 3

# The size of that file: a response takes longer than an update, and there are several of them.
CHANGING_BYTES = 1024 * 1024 + 7


def page(text, *more):
    """A site of one page that says `text`, and the files `more`."""
    return [("/index.html", "text/html; charset=utf-8", f"<p>{text}</p>\n".encode()), *more]


def film(seed, size=None):
    return (FILM, BINARY, random.Random(seed).randbytes(size or publications["FILM_BYTES"]))


def refused(work, reason, step):
    """Requires that `work` is refused, for `reason`."""
    try:
        got = work()
    except PublisherError as error:
        check(reason in str(error), f"{step}: refused for {error!s}, not {reason!r}")
    else:
        check(False, f"{step}: not refused, but {got}")


def check_served(port, files, step):
    """The guest serves exactly `files`, under one revision."""
    for path, kind, data in files:
        status, fields, content = transfer(port, path)
        check(status == 200 and fields["Content-Type"] == kind and content == data,
              f"{step}: {path}: {status}, {len(content)} of {len(data)} bytes, or other ones")


def check_first(port, publisher):
    """A guest with an empty store serves the built-in site and says that nothing was published."""
    check(state(publisher) == (0, None), "a state before anything was published")
    helpers["helpers"]["check_files"](port)
    refused(lambda: roll_back(None, publisher), "there is no revision to go back to", "rollback of nothing")
    check(publish(publications["first"](), publisher) == (1, True), "the first publication is not revision 1")
    check_served(port, publications["first"](), "the first publication")
    check(publish(publications["first"](), publisher) == (1, False), "the same site became another revision")
    print("site publisher: the first site is served without a restart", flush=True)


def check_refusals(port, publisher):
    """What must not be published: the guest says why, and the site stays as it is."""
    before = state(publisher)
    files = page("never")
    whole = writer["publication"](files, expected=before[0])
    cases = [
        ("an HTTP request", request("POST", "/", fields="Host: a\r\nContent-Length: 0\r\n"), "not a publication"),
        ("other bytes", whole[:-1] + b"?", "file 1 has other bytes than its digest says"),
        ("a cut transfer", whole[:-1], "the publication ended early"),
        ("no bytes", b"", "the publication ended early"),
        ("bytes after the end", whole + b"!", "more bytes than the publication has"),
        ("another revision", writer["publication"](files, expected=before[0] + 5),
         f"the site is at revision {before[0]}"),
        ("no index", writer["publication"]([("/a", BINARY, b"a")]), "there is no /index.html"),
        ("a bad path", writer["publication"](page("a", ("/a?b", BINARY, b"a"))), "file 2 has a path"),
        ("a type with a field", writer["publication"](page("a", ("/a", "a\r\nSet-Cookie: b", b"a"))),
         "file 2 has a bad media"),
        ("too many files", writer["publication"](page("a", *((f"/{n}", BINARY, b"") for n in range(MOST_FILES)))),
         f"more than {MOST_FILES} files"),
        ("a missing revision", writer["rollback"](999), "no such revision"),
        ("the empty revision", writer["rollback"](0), "that revision holds no site"),
        ("a large file that is refused at once",
         writer["publication"](page("a", film(1)), expected=before[0] + 5), f"the site is at revision {before[0]}"),
    ]
    for step, data, reason in cases:
        line = tool["ask"](data, publisher)
        check(line is not None and line.startswith("refused: ") and reason in line, f"{step}: {line!r}, not {reason!r}")
    check(state(publisher) == before, "a refused request changed the site")
    check_served(port, publications["first"](), "after the refusals")
    print(f"site publisher: {len(cases)} refusals changed nothing", flush=True)


def check_one_at_a_time(port, publisher):
    """While one client publishes, another is told so. The first then leaves, and nothing of its site is seen: once
    it ends its bytes early, and once its connection breaks, so that nobody waits for an answer."""
    before = state(publisher)
    whole = writer["publication"](page("half", film(2)), expected=before[0])
    for departure in ("an early end", "a reset"):
        with socket.create_connection((HOST, publisher), timeout=10) as stream:
            stream.sendall(whole[:len(whole) // 2])
            time.sleep(1)
            for step, data in (("publication", writer["publication"](page("other"))), ("state", writer["state"]())):
                line = tool["ask"](data, publisher)
                check(line == "refused: busy with another client", f"{step} during a publication: {line!r}")
            check_served(port, publications["first"](), "during a publication")
            if departure == "a reset":
                stream.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
        end = time.monotonic() + LEAVE_WAIT
        while True:
            with contextlib.suppress(PublisherError):
                check(state(publisher) == before, f"a cut publication is seen after {departure}")
                break
            check(time.monotonic() < end, f"after {departure} the client that left still keeps others out")
            time.sleep(0.2)
    print("site publisher: one client at a time, and none that left", flush=True)


def check_readers(port, publisher):
    """Clients read a large file while it changes: each response is one version of it, whole."""
    films = [film(10, CHANGING_BYTES)[2]]
    publish(page("film 0", film(10, CHANGING_BYTES)), publisher)
    done, seen, count = threading.Event(), set(), 0

    def read():
        versions = []
        while not done.is_set():
            status, fields, content = transfer(port, FILM)
            check(status == 200, f"{FILM} during an update: {status}, {fields}")
            check(content in films, f"{FILM} during an update: {len(content)} bytes of no version")
            versions.append(films.index(content))
        return versions

    with concurrent.futures.ThreadPoolExecutor(READERS) as pool:
        readers = [pool.submit(read) for _ in range(READERS)]
        try:
            # A response must be under way when the first update comes.
            time.sleep(1)
            for number in range(1, UPDATES + 1):
                films.append(film(10 + number, CHANGING_BYTES)[2])
                started = time.monotonic()
                publish(page(f"film {number}", film(10 + number, CHANGING_BYTES)), publisher)
                print(f"site publisher: {len(films[-1])} bytes in {time.monotonic() - started:.1f} s "
                      f"with {READERS} readers", flush=True)
            time.sleep(1)
        finally:
            done.set()
        for reader in readers:
            versions = reader.result()
            # A new request never gets an older version than the one before it did.
            check(versions == sorted(versions), f"versions went back: {versions}")
            seen.update(versions)
            count += len(versions)
    check(len(seen) > 1, f"every reader saw one version: {seen}")
    check_served(port, page(f"film {UPDATES}", film(10 + UPDATES, CHANGING_BYTES)), "after the updates")
    print(f"site publisher: {count} whole responses of versions {sorted(seen)} during {UPDATES} updates", flush=True)


def measure(port, publisher):
    """What a client waits for. The numbers are for the reader, and no limits."""
    files = page("measured", film(20))
    started = time.monotonic()
    publish(files, publisher)
    took = time.monotonic() - started
    waits = []
    for _ in range(REQUESTS):
        started = time.monotonic()
        check(transfer(port, "/")[2] == files[0][2], "another page")
        waits.append(1000 * (time.monotonic() - started))
    waits.sort()
    started = time.monotonic()
    check(transfer(port, FILM)[2] == files[1][2], f"{FILM} alone")
    size = len(files[1][2]) / MEBIBYTE
    print(f"site publisher: the page in {waits[REQUESTS // 2]:.1f} ms, 99 of 100 within "
          f"{waits[REQUESTS * 99 // 100]:.1f} ms; a file at {size / (time.monotonic() - started):.2f} MiB/s, "
          f"published at {size / took:.2f} MiB/s", flush=True)


def check_pages(port, publisher):
    """A page that was read before an update still finds the versions of the files it refers to."""
    old, new = publications["first"](), publications["second"]()
    publish(old, publisher)
    check_served(port, old, "before the update")
    publish(new, publisher)
    check_served(port, new, "after the update")
    check_served(port, [file for file in old if file[0].startswith("/v/")], "files of the page before")
    print("site publisher: a page and its files stay together across an update", flush=True)


def check_rollbacks(port, publisher):
    """Going back makes the earlier site the next revision, with its bytes."""
    number, second = state(publisher)
    check(roll_back(None, publisher) == number + 1, "a rollback is not the next revision")
    check_served(port, publications["first"](), "after a rollback")
    check(roll_back(number, publisher) == number + 2, "a rollback to a revision is not the next one")
    check_served(port, publications["second"](), "after a rollback to a revision")
    check(state(publisher) == (number + 2, second), "a rollback has another list of files")
    check(roll_back(1, publisher) == number + 3, "a rollback to the first revision is not the next one")
    check_served(port, publications["first"](), "after a rollback to the first revision")
    print("site publisher: back to the revision before, to a given one and to the first", flush=True)


def check_command(port, publisher):
    """What `make publish-site`, `rollback-site` and `site-state` run."""
    number, listed = state(publisher)

    def run(*arguments):
        done = subprocess.run([sys.executable, "-I", "Tools/publish-site.py", "--port", str(publisher), *arguments],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)
        return done.returncode, done.stdout

    check(run("state") == (0, f"revision {number}, files {listed}\n"), "the command for the state")
    for expected in (f"revision {number + 1}: ", f"revision {number + 1} has these files already"):
        status, said = run("publish")
        check(status == 0 and said.startswith(expected), f"the command to publish: {status}, {said}")
    check(transfer(port, "/")[0] == 200, "no page after the command to publish")
    status, said = run("rollback")
    check((status, said) == (0, f"revision {number + 2}: an earlier site again\n"), f"the rollback: {status}, {said}")
    check(state(publisher) == (number + 2, listed), "the rollback command gave another site")
    status, said = run("rollback", "999")
    check(status == 1 and "no such revision" in said, f"the command for a missing revision: {status}, {said}")
    print("site publisher: the host's command publishes, goes back and tells the state", flush=True)


def check_largest(port, publisher):
    """The largest list the format allows, twice with other bytes: every name of the store's entries changes, and the
    second manifest carries all files of the first."""
    room = MOST_LIST // MOST_FILES - FIXED - len(BINARY)

    def files(text):
        named = []
        for number in range(MOST_FILES - 1):
            data = f"{text} {number}".encode()
            path = writer["versioned"]("/" + "n" * 80, data)
            named.append((path + "n" * (room - len(path)), BINARY, data))
        return page(text, *named)

    for text in ("one", "two", "three"):
        started = time.monotonic()
        publish(files(text), publisher)
        print(f"site publisher: {MOST_FILES} files in {time.monotonic() - started:.1f} s", flush=True)
        served = files(text)
        check_served(port, [served[0], served[1], served[-1]], f"largest list, {text}")
    last = files("two")[-1]
    check(transfer(port, last[0])[2] == last[2], "a carried file of the largest list")
    check(transfer(port, files("one")[-1][0])[0] == 404, "a file is carried through two updates")


def check_small_store(port, publisher):
    """In a store with room for three sites, each publication waits until an older one is gone."""
    check(state(publisher) == (0, None), "the small store holds a site")
    for number in range(1, CROWDED + 1):
        files = page(f"small {number}", film(100 + number, CROWDED_BYTES))
        check(publish(files, publisher)[0] == number, f"small store: revision {number}")
        check_served(port, files, f"small store, revision {number}")
    refused(lambda: publish(page("large", film(1)), publisher), "no space", "a site larger than the store")
    check(state(publisher)[0] == CROWDED, "a site without room changed the revision")
    check_served(port, files, "after the site without room")
    print(f"site publisher: {CROWDED} revisions in a small store, and none too large", flush=True)


def out_of_order(port, step):
    """Requires that the first answer is that the site cannot be served."""
    status = status_of(port, "/")
    check(status == 503, f"{step}: {status} for a site whose index is longer than its manifest says")


def check_repair(port, publisher):
    """A manifest that gives its index another length than the store has is no site. Publishing the same files again
    makes it one, though the manifest names that very publication."""
    files = publications["first"]()
    check(state(publisher) == (2, None), "a site that cannot be served passes for one")
    refused(lambda: roll_back(2, publisher), "that revision holds no site", "a rollback to a broken site")
    check(publish(files, publisher) == (3, True), "the same files did not repair the site")
    check_served(port, files, "after the repair")
    status, _, content = exchange(port, [request("HEAD", "/")])
    check((status, content) == (200, b""), f"HEAD after the repair: {status}, {len(content)} bytes")
    check(publish(files, publisher) == (3, False), "the repaired site became another revision")
    print("site publisher: publishing the same files again repairs a site", flush=True)


@contextlib.contextmanager
def machine(loader, kernel, data, port, publisher):
    """A machine with the disk `data` and its serial console."""
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        cmd = product["fixture"]["machine"](root, disk, 256, serial="unix:serial,server=on,wait=on", monitor="none",
                                           site_port=port, publisher_port=publisher, data=data)
        with subprocess.Popen(cmd, cwd=root) as vm:
            try:
                with product["connect"](vm, root / "serial") as console:
                    yield vm, console
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()


@contextlib.contextmanager
def launched_machine(loader, kernel, data, port, publisher):
    """The same, started by the launcher as `make run-site` does it."""
    ours, theirs = socket.socketpair()
    cmd = [sys.executable, "-I", "Tools/run-uefi.py", loader, kernel, "--site-port", str(port), "--publisher-port",
           str(publisher), "--data-disk", data]
    # A session of its own, so that a failure ends QEMU with the launcher.
    with ours, subprocess.Popen(cmd, stdin=theirs, stdout=theirs, start_new_session=True) as vm:
        theirs.close()
        ours.settimeout(0.2)
        try:
            yield vm, ours
        finally:
            if vm.poll() is None:
                os.killpg(vm.pid, signal.SIGKILL)
                vm.wait()


def boot(loader, kernel, data, visit, start=machine, lives=(1, 1, 1, 1), first=served_again):
    """Boots with the disk `data`, has `first` wait for the site and `visit` use its port and the publisher's, and shuts
    down with every page back, after the `lives` of the storage domain, the web server, the publisher and the driver."""
    storage, server, taker, driver = lives
    free_port = helpers["helpers"]["free_port"]
    port, publisher = free_port(), free_port()
    with start(loader, kernel, data, port, publisher) as (vm, console):
        serial = helpers["helpers"]["Serial"](console)
        log = serial.until(helpers["prompt"], "boot", 45)
        check("network online, site on port 8080, publisher on port 8081\n" in log, log[-1500:])
        first(port, "first answer")
        visit(port, publisher)
        check(product["banner"] in serial.command("version", "version"), "the shell does not answer")
        console.sendall(b"shutdown\r")
        end = serial.until("network stopped", "shutdown", 20) + serial.until("\n", "shutdown line")
        check(f"data disk closed after {storage} lives of the storage domain{ENDED}" in end, end[-900:])
        stopped = f"after {server} lives of the web server, {taker} of the publisher and {driver} of the driver"
        check(end.endswith(stopped + ENDED), end[-900:])
        check(vm.wait(timeout=8) == 0, "power-off failed")
    # The host's own reading of the store, which shares no code with the guest's.
    reader = subprocess.run([sys.executable, "-I", "Tools/read-store.py", data, "0"], stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    check(reader.returncode == 0, f"the store on the disk: {reader.stdout[-900:]}")


def main():
    loader, kernel, images = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory() as work:
        def disk(name):
            data = Path(work) / f"{name}.img"
            data.write_bytes((images / f"{name}.img").read_bytes()[helpers["STORE_OFFSET"]:])
            return data

        left = []

        def first_boot(port, publisher):
            for step in (check_first, check_refusals, check_one_at_a_time, check_readers, check_pages,
                         check_rollbacks, check_largest):
                step(port, publisher)
            # Not beside another machine.
            for other in beside:
                other.result()
            measure(port, publisher)
            publish(publications["second"](), publisher)
            left.append(state(publisher))

        def second_boot(port, publisher):
            check(state(publisher) == left[0], "another revision after the restart")
            check_served(port, publications["second"](), "after the restart")
            check(roll_back(None, publisher) == left[0][0] + 1, "a rollback after the restart")
            check(transfer(port, "/")[2] == page("measured")[0][2], "another site after the rollback")
            check_command(port, publisher)
            print("site publisher: the same revision after a restart, and its history", flush=True)

        vacant = disk("vacant")
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            # These have disks of their own, so they run beside the first.
            beside = [
                pool.submit(boot, loader, kernel, disk("empty"), check_small_store, start=launched_machine),
                pool.submit(boot, loader, kernel, disk("short-index"), check_repair, first=out_of_order),
            ]
            boot(loader, kernel, vacant, first_boot)
        boot(loader, kernel, vacant, second_boot)
    print("EFI site publisher PASS")


if __name__ == "__main__":
    main()
