"""Serve the product's built-in site to the host over QEMU's user network, and check every answer.

The test build of the product also takes two requests that fault the web server and the network driver.
The site must be served again after each, with the shell answering throughout, and must stop with the
guest.
"""
import concurrent.futures
import http.client
from pathlib import Path
import runpy
import socket
import subprocess
import sys
import tempfile
import time

product = runpy.run_path("Tests/UEFI/product.py")
site = runpy.run_path("Tools/site-content.py")
check = product["check"]
prompt = product["prompt"]
prefix = product["name"] + ": "
HOST = "127.0.0.1"

# How long the server waits for the head of a request, and a margin for the clocks of host and guest.
HEAD_WAIT = 10
MARGIN = 4

# How long a restarted server or network may take to answer again.
RECOVERY = 30

# How long a request that breaks the server or the driver is given to show that it gets no answer.
FAULT_WAIT = 5


def free_port():
    """A port of the loopback interface that nothing listens on."""
    with socket.socket() as probe:
        probe.bind((HOST, 0))
        return probe.getsockname()[1]


class Serial:
    """The guest's serial console: what it wrote, and the commands it is sent."""

    def __init__(self, port):
        self.port = port
        self.pending = bytearray()

    def until(self, marker, step, timeout=8):
        deadline = time.monotonic() + timeout
        while marker.encode() not in self.pending:
            check(time.monotonic() < deadline, f"timeout at {step}: {self.pending[-1500:]!r}")
            try:
                chunk = self.port.recv(8192)
            except socket.timeout:
                continue
            check(chunk, f"serial ended at {step}: {self.pending[-1500:]!r}")
            self.pending.extend(chunk)
        end = self.pending.index(marker.encode()) + len(marker.encode())
        text = self.pending[:end].decode(errors="replace").replace("\r\n", "\n")
        del self.pending[:end]
        check("PANIC:" not in text, text[-1500:])
        return text

    def command(self, line, step):
        self.port.sendall(line.encode() + b"\r")
        return self.until(prompt, step)


def exchange(port, chunks, pause=0.0, timeout=HEAD_WAIT + MARGIN):
    """Sends `chunks` in separate segments, reads the whole response, and returns its status, fields and
    content."""
    with socket.create_connection((HOST, port), timeout=timeout) as stream:
        stream.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        for chunk in chunks:
            stream.sendall(chunk)
            time.sleep(pause)
        data = bytearray()
        while chunk := stream.recv(65536):
            data.extend(chunk)
    head, separator, content = bytes(data).partition(b"\r\n\r\n")
    check(separator, f"no end of head: {bytes(data)[:400]!r}")
    lines = head.decode("latin-1").split("\r\n")
    version, status, _ = lines[0].split(" ", 2)
    check(version == "HTTP/1.1", lines[0])
    fields = dict(line.split(": ", 1) for line in lines[1:])
    return int(status), fields, content


def request(method, path, version="HTTP/1.1", fields="Host: someos\r\n"):
    """The bytes of a request without content."""
    return f"{method} {path} {version}\r\n{fields}\r\n".encode()


def check_files(port):
    """Every file arrives whole, with its type and length in bytes; HEAD gives the same fields alone."""
    for path, kind, data in site["resources"]():
        connection = http.client.HTTPConnection(HOST, port, timeout=HEAD_WAIT)
        connection.request("GET", path)
        response = connection.getresponse()
        body = response.read()
        check(response.status == 200 and response.getheader("Content-Type") == kind, f"{path}: {response.status}")
        check(response.getheader("Content-Length") == str(len(data)) and body == data, f"{path}: wrong bytes")
        check(response.getheader("Connection") == "close", f"{path}: kept open")
        connection.close()

        status, fields, content = exchange(port, [request("HEAD", path)])
        check(status == 200 and fields["Content-Length"] == str(len(data)) and content == b"", f"HEAD {path}")
    index = dict((path, data) for path, _, data in site["resources"]())["/index.html"]
    status, _, content = exchange(port, [request("GET", "/?from=test")])
    check(status == 200 and content == index, "the root is not the index")
    status, fields, content = exchange(port, [b"GET http://someos/site.css HTTP/1.1\r\nHost: x\r\n\r\n"])
    check(status == 200 and fields["Content-Type"].startswith("text/css"), "absolute-form target")
    status, _, content = exchange(port, [request("GET", "http://someos?next=/site.css")])
    check(status == 200 and content == index, "the query selected a different file")
    print("site: every file and HEAD", flush=True)


def check_splits(port):
    """A request split anywhere, a byte at a time included, gets the same answer."""
    whole = request("GET", "/site.css")
    expected = exchange(port, [whole])
    check(exchange(port, [bytes([byte]) for byte in whole], pause=0.01) == expected, "byte by byte")
    check(exchange(port, [b"GET /site.css HTTP/1.1\r", b"\nHost: a\r", b"\n\r", b"\n"], pause=0.05) == expected,
          "split line endings")
    print("site: split requests", flush=True)


def check_refusals(port):
    """Each request the server cannot serve gets its status before anything is done."""
    long_line = request("GET", "/" + "a" * 2100)
    big_head = request("GET", "/", fields="Host: a\r\n" + "X-Filler: " + "b" * 9000 + "\r\n")
    cases = [
        (request("GET", "/missing"), 404),
        (request("POST", "/", fields="Host: a\r\nContent-Length: 0\r\n"), 405),
        (request("GET", "/", fields=""), 400),
        (request("GET", "/", fields="Host: a\r\n Folded: b\r\n"), 400),
        (request("GET", "/", fields="Host: a\r\nContent-Length: 0\r\nTransfer-Encoding: chunked\r\n"), 400),
        (b"GET  / HTTP/1.1\r\nHost: a\r\n\r\n", 400),
        (request("GET", "/", fields="Host: a\r\nContent-Length: 5\r\n") + b"hello", 413),
        (long_line, 414),
        (big_head, 431),
        (request("GET", "/", fields="Host: a\r\nTransfer-Encoding: chunked\r\n"), 501),
        (request("GET", "/", version="HTTP/2.0", fields=""), 505),
    ]
    for data, expected in cases:
        status, fields, content = exchange(port, [data])
        check(status == expected, f"{data[:40]!r}: {status} for {expected}")
        check(fields["Content-Length"] == str(len(content)), f"{expected}: wrong length")
        if data.startswith(b"GET "):
            head = exchange(port, [b"HEAD" + data[3:]])
            check(head == (status, fields, b""),
                  f"HEAD error {expected}: got {head[0]}, {len(head[2])} body bytes, fields {head[1]}")
        if expected == 405:
            check(fields.get("Allow") == "GET, HEAD", "405 without Allow")
    print(f"site: {len(cases)} refusals", flush=True)


def check_silent_client(port):
    """A client that sends nothing gets 408 after the server's wait, and holds nobody else up meanwhile."""
    started = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        silent = pool.submit(exchange, port, [])
        # Space out connects to QEMU's forwarded port, keeping both requests open together.
        time.sleep(0.25)
        incomplete = pool.submit(exchange, port, [b"HEAD / HTTP/1.1\r\nHost: test\r\n"])
        time.sleep(0.5)
        for _ in range(8):
            check(exchange(port, [request("GET", "/site.css")])[0] == 200, "a client waited for the silent one")
        check(not silent.done(), "the silent client was answered early")
        try:
            status, fields, _ = silent.result()
        except TimeoutError:
            raise RuntimeError("silent client: no answer") from None
        waited = time.monotonic() - started
        check(status == 408 and HEAD_WAIT - 1 <= waited <= HEAD_WAIT + MARGIN,
              f"silent client: {status} after {waited:.1f} s")
        check(incomplete.result() == (408, fields, b""), "HEAD timeout: expected only 408 headers")
    print(f"site: silent client timed out after {waited:.1f} s, HEAD returned 408 without a body", flush=True)


def served_again(port, step):
    """Waits until the site answers again, and returns how long it took."""
    started = time.monotonic()
    while True:
        try:
            if exchange(port, [request("GET", "/")], timeout=3)[0] == 200:
                return time.monotonic() - started
        except (OSError, RuntimeError, ValueError):
            pass
        check(time.monotonic() - started < RECOVERY, f"{step}: the site did not come back")
        time.sleep(0.5)


def check_faults(port, serial):
    """The web server and the network driver each fault, start again and serve; the shell answers meanwhile."""
    version = f"version\n{product['banner']}\n{prompt}"
    for path, step in (("/test/fault-site", "web server"), ("/test/fault-link", "network driver")):
        # The fault comes before the response: the connection is reset, ends without one, or the driver's
        # next life never learns of it.
        try:
            status = exchange(port, [request("GET", path)], timeout=FAULT_WAIT)[0]
        except (OSError, RuntimeError, ValueError):
            status = None
        check(status is None, f"{path}: answered {status}, so nothing broke")
        took = served_again(port, step)
        reply = serial.command("version", f"version after the {step} fault")
        check(reply.endswith(version), f"shell after the {step} fault: {reply!r}")
        print(f"site: served again {took:.1f} s after a fault of the {step}", flush=True)
    check_files(port)


def run(loader, kernel):
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        port = free_port()
        cmd = product["fixture"]["machine"](root, disk, 256, serial="unix:serial,server=on,wait=on",
                                           monitor="none", site_port=port)
        with subprocess.Popen(cmd, cwd=root) as vm:
            try:
                with product["connect"](vm, root / "serial") as console:
                    serial = Serial(console)
                    log = serial.until(prompt, "boot", 45)
                    check(prefix + "network online, site on port 8080\n" in log, log[-1500:])
                    served_again(port, "first answer")
                    check_files(port)
                    check_splits(port)
                    check_refusals(port)
                    check_silent_client(port)
                    check_faults(port, serial)

                    console.sendall(b"shutdown\r")
                    end = serial.until("network stopped", "shutdown", 20) + serial.until("\n", "shutdown line")
                    # One life of each ended in its fault, and the next at the stop.
                    lives = "network stopped after 2 lives of the web server and 2 of the driver"
                    check(end.endswith(lives + ", all pages returned\n"), end[-600:])
                    check(vm.wait(timeout=8) == 0, "power-off failed")
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()
        try:
            socket.create_connection((HOST, port), timeout=2).close()
            check(False, "the site still answers after the guest stopped")
        except ConnectionRefusedError:
            pass
    print("site: stopped with the guest")


def main():
    loader, kernel = sys.argv[1:]
    run(loader, kernel)
    print("EFI site PASS")


if __name__ == "__main__":
    main()
