"""Serve the published site from the store of a data disk, and check every answer.

Usage: site-publication.py <loader> <kernel> <folder of store images>

The test build's storage domain faults once, in the middle of a file that several clients read. Responses then
end early, but never with other bytes, and the same revision must be served again: also after faults of the
web server and the network driver, and after a restart of the machine with the same disk.
"""
import concurrent.futures
import contextlib
import http.client
from pathlib import Path
import runpy
import socket
import subprocess
import sys
import tempfile
import threading
import time

helpers = runpy.run_path("Tests/UEFI/site.py")
publications = runpy.run_path("Tests/UEFI/site-publications.py")
product = helpers["product"]
check, prompt, exchange, request = (helpers[name] for name in ("check", "prompt", "exchange", "request"))
served_again, HOST = helpers["served_again"], helpers["HOST"]

# The blocks of 4 KiB that lie before the store in an image of the host tests. The guest's disk has none.
STORE_OFFSET = 256 * 4096

# How long a client waits for the next bytes of a large file while others read it too.
FILM_WAIT = 60

# How many connections the server has at once.
PLACES = 8

VERSIONED = "public, max-age=31536000, immutable"
FILM = "/film.bin"
ENDED = ", all pages returned\n"


# Held by the client that connects, until its response begins. QEMU's listener on the host has room for one
# connection that waits, and resets others that come at the same moment: the guest never sees those.
CONNECTING = threading.Lock()


def transfer(port, path, *, arrivals=None):
    """Everything the server sends for a GET of `path` until it ends or resets the connection: the status and the
    fields, and the content as far as it came. Without a whole head the status is None, and the field `Failure`
    says how the connection ended and when. If supplied, arrivals records the time of each nonempty read."""
    data, started, ended = bytearray(), time.monotonic(), "end of the stream"
    try:
        with contextlib.ExitStack() as opened:
            with CONNECTING:
                stream = opened.enter_context(socket.create_connection((HOST, port), timeout=FILM_WAIT))
                stream.sendall(request("GET", path))
                data.extend(stream.recv(65536))
                if arrivals is not None and data:
                    arrivals.append(time.monotonic())
            while chunk := stream.recv(65536):
                if arrivals is not None:
                    arrivals.append(time.monotonic())
                data.extend(chunk)
    except (ConnectionError, socket.timeout) as error:
        ended = type(error).__name__
    head, separator, content = bytes(data).partition(b"\r\n\r\n")
    if not separator:
        return None, {"Failure": f"{ended} after {time.monotonic() - started:.1f} s, {len(data)} bytes"}, b""
    lines = head.decode("latin-1").split("\r\n")
    return int(lines[0].split(" ")[1]), dict(line.split(": ", 1) for line in lines[1:]), content


def check_file(port, path, kind, data):
    caching = VERSIONED if path.startswith("/v/") else "no-cache"
    expected = {"Content-Type": kind, "Cache-Control": caching, "Content-Length": str(len(data)), "Connection": "close"}
    status, fields, content = transfer(port, path)
    check((status, fields) == (200, expected), f"{path}: {status}, {fields}")
    check(content == data, f"{path}: {len(content)} of {len(data)} bytes, or other ones")
    head = exchange(port, [request("HEAD", path)])
    check(head == (200, expected, b""), f"HEAD {path}: {head[0]}, {len(head[2])} bytes")


def check_site(port):
    """Every file of the newest revision, and of the one before those whose paths name their version."""
    files = publications["second"]()
    for path, kind, data in files:
        check_file(port, path, kind, data)
    pages = {path: data for path, _, data in files}
    for path, kind, data in publications["first"]():
        if path.startswith("/v/") and path not in pages:
            check_file(port, path, kind, data)
            break
    else:
        check(False, "the first publication has no file of its own")
    check(exchange(port, [request("GET", "/")])[2] == pages["/index.html"], "the root is not the published index")
    for path in ("/site.css", "/bird.png", "/missing"):
        check(exchange(port, [request("GET", path)])[0] == 404, f"{path}: found beside the published site")
    print("site publication: every file of the revision, and the versioned one of the last", flush=True)


def check_storage_fault(port, serial):
    """Clients read a large file while the storage domain faults: none gets other bytes than the file's."""
    film = {path: data for path, _, data in publications["second"]()}[FILM]
    cut = 0
    for _ in range(3):
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            for status, _, content in pool.map(lambda _: transfer(port, FILM), range(4)):
                check(status in (200, 503, None), f"{FILM}: {status}")
                if status == 200:
                    check(film.startswith(content), f"{FILM}: other bytes than the file's")
                    cut += len(content) < len(film)
        if cut:
            break
    check(cut, "the storage domain did not fault, or nobody noticed")
    took = served_again(port, "storage domain")
    reply = serial.command("version", "version after the storage fault")
    check(product["banner"] in reply, f"shell after the storage fault: {reply!r}")
    print(f"site publication: {cut} responses cut by a fault of the storage domain, served again after {took:.1f} s",
          flush=True)


def check_full_house(port, life):
    """As many clients as the server has places read a large file at once, in the server's `life`."""
    film = {path: data for path, _, data in publications["second"]()}[FILM]
    with concurrent.futures.ThreadPoolExecutor(PLACES) as pool:
        answers = list(pool.map(lambda _: transfer(port, FILM), range(PLACES)))
    found = [f"{status}, {len(content)} bytes, {fields.get('Failure', 'a head')}"
             for status, fields, content in answers]
    check(all(status == 200 and content == film for status, _, content in answers),
          f"{FILM} read by {PLACES} in the {life} life: {found}")
    print(f"site publication: {FILM} read by {PLACES} at once in the {life} life of the web server", flush=True)


def check_leavers(port):
    """Clients that leave in the middle of a large file hold nothing: more of them than the server has places."""
    for _ in range(12):
        with contextlib.closing(http.client.HTTPConnection(HOST, port, timeout=FILM_WAIT)) as client:
            client.request("GET", FILM)
            with client.getresponse() as response:
                check(response.status == 200 and response.length == publications["FILM_BYTES"],
                      f"no file to leave: {response.status}, length {response.length}")
                check(response.read(4096), "no file bytes to leave")
    served_again(port, "clients that left")
    print("site publication: 12 clients left in the middle", flush=True)


def check_other_faults(port):
    for path, step in (("/test/fault-site", "web server"), ("/test/fault-link", "network driver")):
        try:
            status = exchange(port, [request("GET", path)], timeout=helpers["FAULT_WAIT"])[0]
        except (OSError, RuntimeError, ValueError):
            status = None
        check(status is None, f"{path}: answered {status}, so nothing broke")
        took = served_again(port, step)
        index = exchange(port, [request("GET", "/")])[2]
        check(index == dict((path, data) for path, _, data in publications["second"]())["/index.html"],
              f"another site after the fault of the {step}")
        print(f"site publication: served again {took:.1f} s after a fault of the {step}", flush=True)


def boot(loader, kernel, data, row, visit, lives=(1, 1, 1), writable=True):
    """Boots with the disk `data`, requires `row` in the summary, has `visit` look at the site, and shuts down after
    the `lives` of the storage domain, the web server and the driver. No storage life is counted when None."""
    before = product["fixture"]["digest"](data)
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        port = helpers["free_port"]()
        cmd = product["fixture"]["machine"](root, disk, 256, serial="unix:serial,server=on,wait=on", monitor="none",
                                           site_port=port, data=data, data_writable=writable)
        with subprocess.Popen(cmd, cwd=root) as vm:
            try:
                with product["connect"](vm, root / "serial") as console:
                    serial = helpers["Serial"](console)
                    log = serial.until(prompt, "boot", 45)
                    check(f"Data disk: {row}\n" in log, log[-1500:])
                    visit(port, serial)
                    console.sendall(b"shutdown\r")
                    end = serial.until("network stopped", "shutdown", 20) + serial.until("\n", "shutdown line")
                    storage, server, driver = lives
                    closed = f"data disk closed after {storage} lives of the storage domain{ENDED}"
                    check((closed in end) == (storage is not None), end[-900:])
                    stopped = f"after {server} lives of the web server, 1 of the publisher and {driver} of the driver"
                    check(end.endswith(stopped + ENDED),
                          end[-900:])
                    check(vm.wait(timeout=8) == 0, "power-off failed")
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()
    check(before == product["fixture"]["digest"](data), "the disk changed, though nobody may write it")


def first_boot(port, serial):
    served_again(port, "first answer")
    check_site(port)
    check(transfer(port, "/test/change-site")[0] == 200, "the server's changes were not refused")
    check_storage_fault(port, serial)
    check_full_house(port, "first")
    check_leavers(port)
    check_other_faults(port)
    check_full_house(port, "second")
    check_site(port)


def second_boot(port, _):
    served_again(port, "first answer after the restart")
    check_site(port)


def unreadable(port, serial):
    """A site that was published and cannot be read is not replaced by the built-in one."""
    for path in ("/", "/index.html", "/site.css"):
        answer = status_of(port, path)
        check(answer == 503, f"{path}: {answer} for a site that cannot be read")
    check(product["banner"] in serial.command("version", "version"), "the shell does not answer")


def built_in(port, _):
    served_again(port, "first answer of the built-in site")
    helpers["check_files"](port)


def status_of(port, path, attempts=20):
    """The status for `path`, once the network takes connections."""
    for _ in range(attempts):
        status = transfer(port, path)[0]
        if status is not None:
            return status
        time.sleep(0.5)
    return None


def main():
    loader, kernel, images = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory() as work:
        def disk(name):
            data = Path(work) / f"{name}.img"
            data.write_bytes((images / f"{name}.img").read_bytes()[STORE_OFFSET:])
            return data

        answers = {}

        def check_index(port, _):
            status = status_of(port, "/")
            head = exchange(port, [request("HEAD", "/")])
            answers[name] = (status, head[0], len(head[2]))

        for name in ("no-index", "short-index"):
            boot(loader, kernel, disk(name), "Store, 16 MiB", check_index)
        check(all(value == (503, 503, 0) for value in answers.values()),
              f"expected 503 for GET and HEAD without a HEAD body, got {answers}")
        print("site publication: 503 for missing index and wrong length on GET and HEAD", flush=True)

        site, no_manifest, empty = map(disk, ("site", "no-manifest", "empty"))
        boot(loader, kernel, site, "Store, 16 MiB", first_boot, lives=(2, 2, 2))
        boot(loader, kernel, site, "Store, 16 MiB", second_boot)
        print("site publication: the same revision after a restart", flush=True)
        boot(loader, kernel, no_manifest, "Store, 16 MiB", unreadable)
        boot(loader, kernel, site, "Unusable", unreadable, lives=(None, 1, 1), writable=False)
        print("site publication: 503 for a site that cannot be read", flush=True)
        boot(loader, kernel, empty, "Store, 3 MiB", built_in)
        print("site publication: the built-in site beside an empty store", flush=True)
    print("EFI site publication PASS")


if __name__ == "__main__":
    main()
