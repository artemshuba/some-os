"""Verify the window manager with the actual tablet, keyboard, EL0 stdout and GPU scanout."""
import json
import os
from pathlib import Path
import runpy
import socket
import subprocess
import sys
import time

BOOT = Path(__file__).parent
pointer = runpy.run_path(str(BOOT / "check-pointer.py"))
graphics = runpy.run_path(str(BOOT / "graphics-reference.py"))
header = runpy.run_path(str(BOOT / "check-display.py"))["ppm_header"]
banner = runpy.run_path("Tests/UEFI/product.py")["banner"]


def line_matches(frame, text, x, y, ink="ffbd8c"):
    glyphs = graphics["strike"](16)
    for char in text:
        for dy, bits in enumerate(glyphs[char]):
            for dx in range(8):
                offset = 3 * ((y + dy) * 640 + x + dx)
                color = bytes.fromhex(ink if bits & (128 >> dx) else "151619")
                if frame[offset:offset + 3] != color:
                    return False
        x += 8
    return True


def drive(directory, monitor, timeout, process, interactive):
    log = directory / "serial-raw.log"
    deadline = time.monotonic() + int(timeout) - 2
    mark = 0

    def wait(marker):
        nonlocal mark
        while time.monotonic() < deadline and process.poll() is None:
            data = log.read_text() if log.exists() else ""
            index = data.find(marker, mark)
            if index >= 0:
                mark = index + len(marker)
                return
            time.sleep(0.01)
        raise SystemExit(f"DESKTOP: missing {marker}")

    wait("both windows visible")
    with socket.socket(socket.AF_UNIX) as connection:
        connection.settimeout(4)
        connection.connect(monitor)
        stream = connection.makefile("rb")
        assert "QMP" in json.loads(stream.readline())

        def execute(command, **arguments):
            connection.sendall(json.dumps({"execute": command, "arguments": arguments}).encode() + b"\n")
            while True:
                result = json.loads(stream.readline())
                if "event" not in result:
                    if "error" in result:
                        raise SystemExit(f"DESKTOP: {result}")
                    return

        def send(*events):
            execute("input-send-event", events=events)

        def key(code):
            send(pointer["key"](code, True), pointer["key"](code, False))

        def at(x, y, down):
            send(*pointer["motion"]("abs", round(32767 * x / 639), round(32767 * y / 479)),
                 pointer["button"]("left", down))

        def click(x, y):
            at(x, y, True)
            at(x, y, False)

        def drag(x, y, dx, dy):
            at(x, y, True)
            send(*pointer["motion"]("abs", round(32767 * (x + dx) / 639), round(32767 * (y + dy) / 479)))
            at(x + dx, y + dy, False)

        def shot():
            path = directory / "scanout.ppm"
            execute("screendump", filename=str(path))
            frame = header(path.read_bytes())
            if not frame or frame[:2] != (640, 480):
                raise SystemExit("DESKTOP: wrong display size")
            return frame[2]

        def command(name):
            for code in [*name, "ret"]:
                key(code)
                time.sleep(0.03)

        def version(row):
            command("version")
            wait("foreground output ")
            while time.monotonic() < deadline:
                image = shot()
                if line_matches(image, banner, 46, row):
                    return image
                time.sleep(0.06)
            raise SystemExit("DESKTOP: program output did not reach terminal pixels")

        execute("qmp_capabilities")
        if interactive:
            command("about")
            lines = [banner, "Architecture: AArch64", "CPU cores: 2", "Memory: 128 MiB",
                     "Display: 640x480", "Graphics: VirtIO GPU", "Keyboard: VirtIO"]
            while time.monotonic() < deadline:
                image = shot()
                if all(line_matches(image, line, 46, 146 + i * 18) for i, line in enumerate(lines)):
                    if line_matches(image, "someOS> ", 46, 272, ink="ff824e"):
                        break
                time.sleep(0.06)
            else:
                raise SystemExit("DESKTOP: about did not print the complete boot summary and prompt")
            graphics["save_png"](image, directory / "about.png")
            command("shutdown")
            return

        first = version(146)
        for x, y in [(18, 10), (180, 77), (150, 446)]:
            offset = 3 * (y * 640 + x)
            if first[offset:offset + 3] != bytes.fromhex("ff713e"):
                raise SystemExit("DESKTOP: missing system accent")
        graphics["save_png"](first, directory / "desktop.png")
        drag(430, 139, -139, -16)
        wait("focus 0 system 209 110 268 244 mode 0")
        drag(472, 349, 54, 26)
        wait("focus 0 system 209 110 322 270 mode 0")
        overlap = 3 * (116 * 640 + 310)
        if shot()[overlap:overlap + 3] != bytes.fromhex("ff713e"):
            raise SystemExit("DESKTOP: raised window did not cover terminal")
        key("x")
        wait("system input 120")
        click(490, 123)
        wait("focus 0 system 10 38 620 390 mode 0")
        click(589, 53)
        wait("focus 0 system 209 110 322 270 mode 0")
        click(464, 123)
        wait("focus 1 system 209 110 322 270 mode 2")
        start = mark
        click(205, 457)
        wait("focus 0 system 209 110 322 270 mode 2")
        if "mode 1" in log.read_text()[start:mark]:
            raise SystemExit("DESKTOP: minimize completed before reversal")
        wait("focus 0 system 209 110 322 270 mode 0")
        click(464, 123)
        wait("focus 1 system 209 110 322 270 mode 1")
        click(205, 457)
        wait("focus 0 system 209 110 322 270 mode 0")
        key("f8")
        wait("inspector stalled with 4096 bytes")
        click(516, 124)
        wait("window closed 0")
        wait("focus 1 system 209 110 322 270 mode 3")
        version(182)
        drag(130, 86, 70, 60)
        wait("terminal 300 102 132")
        before = shot()
        if not line_matches(before, banner, 116, 242):
            raise SystemExit("DESKTOP: moved terminal lost its contents")
        key("f6")
        wait("scene 2 focus 1 system 209 110 322 270 mode 3 terminal 300 102 132")
        if shot() != before:
            raise SystemExit("DESKTOP: restored scanout changed")
        key("esc")


def boot(kernel, timeout, exceptions, interactive):
    directory = Path(kernel).parent / ("interactive" if interactive else "session")
    mode = "desktop" if interactive else "desktop-check"
    directory.mkdir(exist_ok=True)
    monitor = os.path.relpath(directory / "q.sock")
    log = directory / "serial-raw.log"
    log.unlink(missing_ok=True)
    Path(monitor).unlink(missing_ok=True)
    flags = os.environ["QEMU_MACHINE_FLAGS"] + f" -qmp unix:{monitor},server=on,wait=off"
    flags += " -device virtio-keyboard-device -device virtio-tablet-device"
    process = subprocess.Popen(["sh", "Tests/Boot/boot-test.sh", "--expect", "pass", "--timeout", timeout,
                                "--qemu-arg", "-append", "--qemu-arg", f"graphics={mode}", kernel, directory],
                               env=dict(os.environ, QEMU_MACHINE_FLAGS=flags))
    try:
        drive(directory, monitor, timeout, process, interactive)
    finally:
        status = process.wait(timeout=int(timeout) + 10)
    serial = log.read_text()
    if interactive and ("Powering off" not in serial or "window closed 0" not in serial):
        raise SystemExit("DESKTOP: shutdown did not close the workspace")
    if not interactive and serial.count("foreground output ") != 2:
        raise SystemExit("DESKTOP: missing foreground output")
    if status or "port quiet, quotas, slots and pages returned" not in serial:
        raise SystemExit("DESKTOP: incomplete session or leaked resources")
    mode_flags = [] if interactive else ["--foreground"]
    subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--expect", "power-off", *mode_flags,
                    *exceptions, directory / "qemu.log"], check=True)


if __name__ == "__main__":
    boot(sys.argv[1], sys.argv[2], sys.argv[3:], interactive=True)
    print("DESKTOP: about and shutdown verified with both windows open")
    boot(sys.argv[1], sys.argv[2], sys.argv[3:], interactive=False)
    print("DESKTOP: two commands, focus, resize, animation reversal, stalled client and display recovery verified")
