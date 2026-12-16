"""Read the actual QEMU screen against original BDF rows, independently of the Swift rasterizer."""
import functools
import gzip
from pathlib import Path
import runpy
import socket
import subprocess
import sys
import tempfile
import time

keyboard = runpy.run_path("Tests/UEFI/keyboard.py")
product = keyboard["product"]
check = product["check"]
prompt = product["prompt"]
background, log, text, accent, orange, rule = (
    bytes.fromhex(value) for value in ("151619", "eca577", "ffbd8c", "ff824e", "ff713e", "955238")
)
bird = Path("Fonts/SwiftBird.txt").read_text(encoding="utf-8").splitlines()


@functools.cache
def glyphs(height):
    with gzip.open(f"Fonts/Terminus/ter-u{height}n.bdf.gz", "rt") as source:
        entries = source.read().split("\nSTARTCHAR ")[1:]
    patterns = {}
    for entry in entries:
        code = int(entry.split("ENCODING ")[1].splitlines()[0])
        if 32 <= code <= 126 or 0x2580 <= code <= 0x259F or code == 0x2500:
            lines = entry.split("\nBITMAP\n")[1].split("\nENDCHAR")[0].splitlines()
            patterns[chr(code)] = [int(line, 16) for line in lines]
    return patterns


def find_line(image, mode, size, string, color, first=0, column=0):
    """Match complete cells including blank pixels. Return the row or None while a frame is pending."""
    width, height = mode
    scale = 2 if size == 64 else 1
    strike = size // scale
    font = glyphs(strike)
    header = f"P6\n{width} {height}\n255\n".encode()
    # QEMU 11.1.4 pads odd RGB rows to four bytes in a monitor dump (1441 pixels give 4324 bytes).
    stride, remainder = divmod(len(image) - len(header), height)
    if not image.startswith(header) or remainder or stride not in (width * 3, (width * 3 + 3) & ~3):
        return None
    cw = size // 2
    left = (width - max(80, width // cw - 4) * cw) // 2
    rows = max(30, height // size - 2)
    top = (height - rows * size) // 2
    bits = 8 if strike == 16 else 16
    expected = [b"".join(color if font[c][y // scale] & (1 << (bits - 1 - x // scale)) else background
                         for c in string for x in range(cw)) for y in range(size)]
    for row in range(first, rows):
        offset = len(header) + (top + row * size) * stride + (left + column * cw) * 3
        for line in expected:
            if not image.startswith(line, offset):
                break
            offset += stride
        else:
            return row
    return None


def check_panel(image, mode, size, top, fields):
    """Match the actual characters at fixed offsets, including all the blank cells around the wings."""
    def cells(row, column, string, color):
        at = top + row
        check(find_line(image, mode, size, string, color, at, column) == at,
              f"{mode}: wrong row {at}, column {column}: {string!r}")

    for row, line in enumerate(bird):
        cells(row, 2, line.ljust(32), orange)
    cells(2, 40, product["banner"], accent)
    cells(3, 40, "─" * 30, rule)
    for row, (label, value) in enumerate(fields, 5):
        cells(row, 40, label, log)
        cells(row, 56, value, text)


def exercise(root, disk, mode, size, ram):
    cmd = product["fixture"]["machine"](root, disk, ram, serial="unix:serial,server=on,wait=on",
                                         monitor="stdio", keyboard=True, resolution=mode)
    cores = 4 if mode == (1441, 901) else 2
    cmd[cmd.index("-smp") + 1] = str(cores)
    display = f"{mode[0]}x{mode[1]}" if size else "Serial only"
    fields = [("Architecture", "AArch64"), ("CPU cores", str(cores)), ("Memory", f"{ram} MiB"),
              ("Display", display), ("Graphics", "VirtIO GPU" if size else "Unavailable"), ("Keyboard", "VirtIO")]
    summary = product["banner"] + "\n" + "".join(f"{key}: {value}\n" for key, value in fields)
    with (root / "monitor").open("wb") as output, subprocess.Popen(
        cmd, cwd=root, stdin=subprocess.PIPE, stdout=output, stderr=subprocess.STDOUT
    ) as vm:
        def until(marker):
            limit = time.monotonic() + 45
            data = bytearray()
            while not data.endswith(marker.encode()):
                check(time.monotonic() < limit, f"waiting for {marker!r}: {data[-500:]!r}")
                try:
                    chunk = port.recv(8192)
                except socket.timeout:
                    continue
                check(chunk and b"PANIC:" not in chunk, f"serial stopped: {data[-500:]!r} {chunk!r}")
                data.extend(chunk)
            return data.decode(errors="replace").replace("\r\n", "\n")

        def screen(string, color, first=0, column=0):
            limit = time.monotonic() + 12
            path = root / "frame.ppm"
            while time.monotonic() < limit:
                path.unlink(missing_ok=True)
                keyboard["monitor"](vm, "screendump frame.ppm")
                time.sleep(0.15)
                if path.exists():
                    image = path.read_bytes()
                    row = find_line(image, mode, size, string, color, first, column)
                    if row is not None:
                        return image, row
            raise RuntimeError(f"{mode}: no pixels matching {string!r}")

        try:
            with product["connect"](vm, root / "serial") as port:
                boot = until(prompt)
                check(summary in boot and "page frames:" in boot, boot[-900:])
                if size:
                    label = f"display online {mode[0]}x{mode[1]}"
                    check(label in boot, boot[-900:])
                    image, row = screen(prompt, accent)
                    check(row == 17, "unexpected prompt row")
                    check_panel(image, mode, size, 1, fields)
                    check(find_line(image, mode, size, "Type help for commands.", text) == 16, "hint")
                else:
                    check("display online" not in boot, boot[-900:])
                    if mode:
                        check("unavailable, serial only" in boot, boot[-900:])

                keyboard["type_keys"](vm, [*"versiox", "backspace", "n", "ret"])
                check(until(prompt) == f"versiox\b \bn\n{product['banner']}\n{prompt}", "keyboard edit")
                if size:
                    # The answer must be right below the typed line.
                    image, reply = screen(product["banner"], text, row + 1)
                    check(reply == row + 1, "version reply row")
                port.sendall(b"help\r")
                check("List commands" in until(prompt), "help")
                if size:
                    screen("shutdown  Power off", text)
                # Exercise the real key queue as well as serial-only fallback.
                if mode == (1280, 720):
                    keyboard["type_keys"](vm, [*"about", "ret"])
                else:
                    port.sendall(b"about\r")
                check(until(prompt) == "about\n" + summary + prompt, "about reply")
                if size:
                    image, title = screen(product["banner"], accent, first=4, column=40)
                    check_panel(image, mode, size, title - 2, fields)
                    check(find_line(image, mode, size, prompt, accent, title + 13) == title + 13, "new prompt")
                if mode == (1280, 720):
                    # An unpaced stream used to fill the graphical queue and leave only serial.
                    started = time.monotonic()
                    for _ in range(128):
                        port.sendall(b"version\r")
                        check(until(prompt) == f"version\n{product['banner']}\n{prompt}", "burst reply")
                    port.sendall(b"missing\r")
                    until(prompt)
                    image, row = screen("Unknown command. Type help for commands.", text)
                    check(row == 32 and find_line(image, mode, size, prompt, accent, row + 1) == 33,
                          "graphical prompt lost after burst")
                    print(f"EFI terminal: command burst and final frame in {time.monotonic() - started:.2f}s", flush=True)
                if mode == (640, 480):
                    for _ in range(10):
                        port.sendall(b"help\r")
                        until(prompt)
                    port.sendall(b"missing\r")
                    until(prompt)
                    image, row = screen("Unknown command. Type help for commands.", text)
                    check(row == 28 and orange not in image, "scroll")
                port.sendall(b"shutdown\r")
                until("Powering off\r\n")
                check(vm.wait(timeout=8) == 0, "shutdown")
        finally:
            if vm.poll() is None:
                vm.kill()
                vm.wait()


if __name__ == "__main__":
    modes = [
        ((1280, 720), 20, 128), ((640, 480), 16, 128), ((1441, 901), 24, 128),
        ((1920, 1080), 32, 128), ((3840, 2160), 64, 256),
        # Too little RAM for two 4K buffers, an unsupported mode, then a machine without a GPU.
        ((3840, 2160), None, 128), ((4096, 768), None, 256), (None, None, 128),
    ]
    for mode, size, ram in modes:
        print(f"EFI terminal: {mode}, cell height {size}, {ram} MiB", flush=True)
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            disk = root / "boot.img"
            subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", *sys.argv[1:], disk], check=True)
            exercise(root, disk, mode, size, ram)
    print("EFI terminal PASS")
