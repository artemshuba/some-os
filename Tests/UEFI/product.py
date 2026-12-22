"""Exercise the real kernel on a writable disposable GPT disk. Never boot with -kernel."""
import os
from pathlib import Path
import pty
import re
import runpy
import select
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time

fixture = runpy.run_path("Tests/UEFI/boot.py")
check = fixture["check"]
name = fixture["SYSTEM_NAME"]
identity = Path("Kernel/someOS/SystemIdentity.swift").read_text()
version = re.search(r'let version: StaticString = "([^"]+)"', identity)[1]
prompt = f"{name}> "
banner = f"{name} {version}"
page = 4096
# The label before the bytes of the `hello` probe in a kernel that carries it (Kernel/Arch/aarch64/Box/bundle.S).
hello_label = b"\0arch_program_hello\0"


# What `help` lists between the interpreter's own commands.
shipped = (("version", "Show system version"), ("greet", "Greet someone by name"),
           ("count", "Count lines of input"))


def help_text(commands=shipped):
    """The reply to `help`, without the next prompt, for a catalog of these commands."""
    rows = [("help", "List commands"), ("about", "Show system information"), *commands, ("shutdown", "Power off")]
    return "".join(f"{command}{' ' * max(2, 10 - len(command))}{description}\n" for command, description in rows)


def verify_memory(root, symbols, ram, output, guarded):
    """Independently count page numbers in the actual map, after the guest ran."""
    window = (root / "window").read_bytes()
    base = symbols["DEVICE_TREE_BASE"]
    header = symbols["HEADER_OFFSET"]
    magic, abi, length, size, revision, stride, count = struct.unpack_from("<8s6I", window, header)
    check((magic, abi, length, revision) == (b"SOMEBOOT", 2, page, 1), "handoff header")
    check(size == struct.unpack_from(">I", window, 4)[0] <= header, "tree size")
    check(stride >= 40 and stride % 8 == 0 and count and count % stride == 0, "descriptor layout")
    bank = range(base // page, (base + (ram << 20)) // page)
    free = set()
    loader = set()
    start = header + length
    for at in range(start, start + count, stride):
        kind, address, pages, attributes = struct.unpack_from("<I4xQ8xQQ", window, at)
        first = address // page
        extent = range(max(first, bank.start), min(first + pages, bank.stop))
        if kind == 2:
            loader.update(extent)
        if kind == 7 and attributes & 8 and not attributes >> 63:
            free.update(extent)

    guard = symbols["SLOT_END"] // page
    check(loader.issuperset(range(bank.start, guard)), "loader windows")
    # This QEMU profile has no reserved-memory subtree. Also account for the FDT reserve map.
    at = struct.unpack_from(">I", window, 16)[0]
    while True:
        address, size = struct.unpack_from(">QQ", window, at)
        if not address and not size:
            break
        free.difference_update(range(address // page, (address + size + page - 1) // page))
        at += 16

    bitmap = (len(bank) + page * 8 - 1) // (page * 8)
    expected = f"{name}: page frames: {len(bank)}, free {len(free) - bitmap}"
    check(expected in output.splitlines(), "frame count disagrees with EFI: " + expected + "\n" + output[-1200:])
    if guarded:
        check(guard in loader and guard not in free, "missing loader sentinel")
        check((root / "guard").read_bytes() == bytes([0x5a]) * page, "reserved page overwritten")
        used = int(re.search(r"boot tables used: (\d+)", output)[1])
        print(f"{ram} MiB: sentinel preserved under pressure, {used} boot table pages used", flush=True)
    print(f"{ram} MiB: {expected}, verified against EFI", flush=True)


def connect(vm, path):
    deadline = time.monotonic() + 10
    while not path.exists():
        check(vm.poll() is None and time.monotonic() < deadline, "serial socket unavailable")
        time.sleep(0.02)
    port = socket.socket(socket.AF_UNIX)
    port.settimeout(1)
    port.connect(str(path))
    return port


def interact(port, guarded, broken):
    """Require the exact response to each request before writing the next command."""
    transcript = bytearray()
    taken = 0

    def until(marker, timeout=8):
        """What comes up to the marker. What follows it in the same read waits for the next call."""
        nonlocal taken
        before = taken
        deadline = time.monotonic() + timeout
        while marker.encode() not in transcript[before:]:
            check(time.monotonic() < deadline, f"waiting for {marker!r}: {transcript[-1500:]!r}")
            try:
                chunk = port.recv(8192)
            except socket.timeout:
                continue
            check(chunk, f"serial ended: {transcript[-1500:]!r}")
            transcript.extend(chunk)
            if not broken:
                check(b"PANIC:" not in transcript, transcript[-1200:].decode(errors="replace"))
        taken = transcript.index(marker.encode(), before) + len(marker.encode())
        return transcript[before:taken].decode(errors="replace").replace("\r\n", "\n")

    if broken:
        log = until(f"{name}: PANIC: invalid EFI memory handoff", 40)
        check(fixture["LOADED"] in log and "page frames:" not in log and prompt not in log, log[-1200:])
        return log

    log = until(prompt, 45)
    markers = [fixture["APPLICATION"], fixture["LOADED"], f"{name}: running on aarch64 at EL1",
               f"{name}: translation on:", f"{name}: page frames:", f"{name}: timer interrupt",
               "block at none, gpu at", ", boot disk at 0x",
               f"{name}: cpus: 2 started, each ticking on its own timer", f"{name}: scheduler online"]
    if guarded:
        markers.extend(f"{name}: heartbeat {i}\n" for i in range(1, 4))
    markers.extend([banner + "\n", prompt])
    cursor = 0
    for marker in markers:
        at = log.find(marker, cursor)
        check(at >= cursor, f"expected {marker!r}: {log[-1500:]}")
        cursor = at + len(marker)
    check(("heartbeat " in log) == guarded, "unexpected heartbeat")
    check(all(text not in log for text in ("BOOT PASS", "PANIC:", "fixture:", "domain author:", "box first:")),
          log[-1200:])
    summary = log[log.index(banner + "\n"):].split("Type help for commands.")[0].rstrip("\n")
    check(summary.endswith("Keyboard: Serial only"), summary)
    # Instrumented boots report the result of joining each EL0 child. A built-in
    # printing the same banner must not satisfy this check.
    version_reply = banner + ("\nversion: exited with 0" if guarded else "")
    greeted = "\ngreet: exited with 0" if guarded else ""
    # Only the instrumented kernel carries hello, and neither runs it: it is not a shell command.
    unknown = "Unknown command. Type help for commands."

    def expect(command, response):
        port.sendall((command + "\r").encode())
        reply = until(prompt)
        check(reply == f"{command}\n{response}\n{prompt}", repr(reply))

    # Exercise consecutive launches and a later one after built-ins and errors.
    # BoxTurnoverDemonstration checks bulk resource reclamation in the direct suite.
    expect("version", version_reply)
    expect("version", version_reply)
    expect("about", summary)
    expect("help", help_text().rstrip("\n"))
    expect("missing", unknown)
    expect("hello", unknown)
    expect("hello Ada", unknown)
    expect("version", version_reply)

    # Operands, an answer and usage errors of the other shipped programs.
    for operand, someone in (("Ada", "Ada"), ('"Ada Lovelace"', "Ada Lovelace"), ('""', "")):
        expect(f"greet {operand}", f"Hello, {someone}!{greeted}")
    expect("greet a b", "usage: greet [name]\ngreet: exited with 2")
    expect("count a", "usage: count\ncount: exited with 2")

    # Programs joined by a bar, each told in its order, and a refusal that names the command it is about.
    joined = "\nversion: exited with 0\ncount: exited with 0" if guarded else ""
    expect("version | count", "1" + joined)
    expect("version | missing", "missing: " + unknown)

    # One paste holds a command, the answer it asks for and the next command.
    port.sendall(b"greet\r\nAda\r\nversion\r\n")
    reply = until(prompt)
    check(reply == f"greet\nWhat is your name?\nAda\nHello, Ada!{greeted}\n{prompt}", repr(reply))
    reply = until(prompt)
    check(reply == f"version\n{version_reply}\n{prompt}", repr(reply))

    port.sendall(b"shutdown\r")
    until("Powering off\r\n")
    return log


def boot(root, disk, symbols, ram, *, guarded=False, broken=False):
    """Capture physical bytes from the stopped machine, before destroying its private RAM."""
    cmd = fixture["machine"](root, disk, ram, serial="unix:serial,server=on,wait=on", monitor="stdio", writable=True)
    with subprocess.Popen(cmd + ["-no-shutdown"], cwd=root, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT) as vm:
        try:
            with connect(vm, root / "serial") as port:
                log = interact(port, guarded, broken)
            time.sleep(0.25)
            command = "info status\n"
            if not broken:
                command += f"pmemsave {symbols['DEVICE_TREE_BASE']:#x} {symbols['DEVICE_TREE_RESERVE']:#x} window\n"
                if guarded:
                    command += f"pmemsave {symbols['SLOT_END']:#x} {page:#x} guard\n"
            report = vm.communicate((command + "quit\n").encode(), timeout=6)[0].decode(errors="replace")
            check(vm.returncode == 0 and "paused (shutdown)" in report, report[-1200:])
        finally:
            if vm.poll() is None:
                vm.kill()
                vm.wait()
    if not broken:
        verify_memory(root, symbols, ram, log, guarded)


def use_launcher(loader, kernel):
    """Start the launcher as a person does, on a terminal of its own, where Ctrl+C is the guest's."""
    process, terminal = pty.fork()
    if process == 0:
        # Leave the host's default port free. The site test uses its own forwarded port.
        os.execv(sys.executable, [sys.executable, "-I", "Tools/run-uefi.py", str(loader), str(kernel), "--no-network"])
    transcript = bytearray()

    def until(marker, timeout=8):
        """What came up to the marker, or up to the launcher's end without one."""
        before = len(transcript)

        def shown():
            # The host's terminal puts a return of its own before every line feed.
            return transcript[before:].decode(errors="replace").replace("\r\r\n", "\n")

        deadline = time.monotonic() + timeout
        while marker is None or marker not in shown():
            check(time.monotonic() < deadline, f"the launcher shows no {marker!r}: {transcript[-900:]!r}")
            if not select.select([terminal], [], [], 0.2)[0]:
                continue
            try:
                chunk = os.read(terminal, 8192)
            except OSError:
                chunk = b""
            if not chunk:
                check(marker is None, f"the launcher ended before {marker!r}: {transcript[-900:]!r}")
                break
            transcript.extend(chunk)
        return shown()

    status = None
    try:
        startup = until(prompt, 45)
        check("network online" not in startup and "network unavailable" not in startup, startup)
        os.write(terminal, b"greet\r")
        until("What is your name?\n")
        os.write(terminal, b"\x03")
        reply = until(prompt)
        check(reply == f"^C\n{prompt}", repr(reply))
        os.write(terminal, b"version\r")
        reply = until(prompt)
        check(reply == f"version\n{banner}\n{prompt}", repr(reply))
        os.write(terminal, b"shutdown\r")
        until(None)
        status = os.waitpid(process, 0)[1]
    finally:
        if status is None:
            # The launcher leads the terminal's session, with QEMU in its group.
            os.killpg(process, signal.SIGKILL)
            os.waitpid(process, 0)
        os.close(terminal)
    check(status == 0, f"the launcher ended with {status}")


def main():
    out, product, instrumented = map(Path, sys.argv[1:])
    check(hello_label not in product.read_bytes(), "the product kernel carries hello")
    check(hello_label in instrumented.read_bytes(), "the instrumented kernel does not carry hello")
    symbols = {key: int(value, 16) for value, _, key in
               (line.split() for line in (out / "fixture.nm").read_text().splitlines() if len(line.split()) == 3)}
    for variant, ram in (("normal", 128), ("normal", 256), ("GUARD", 128), ("GUARD", 256), ("BAD_HEADER", 128)):
        print(f"EFI kernel: {variant}, {ram} MiB", flush=True)
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            disk = root / "boot.img"
            loader = out / variant / "BOOTAA64.EFI"
            kernel = instrumented if variant == "GUARD" else product
            subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
            fixture["verify"](disk, loader, kernel)
            before = fixture["digest"](disk)
            boot(root, disk, symbols, ram, guarded=variant == "GUARD", broken=variant == "BAD_HEADER")
            check(before == fixture["digest"](disk), "boot changed the disk")
    print("EFI kernel: launcher on a terminal", flush=True)
    use_launcher(out / "normal/BOOTAA64.EFI", product)
    print("EFI kernel: memory, timers, scheduler, serial commands and disk preservation passed")


if __name__ == "__main__":
    main()
