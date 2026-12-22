"""Verify the window manager with the actual tablet, keyboard, EL0 stdout and GPU scanout."""
import io
import json
import os
from pathlib import Path
import runpy
import shlex
import socket
import subprocess
import sys
import time

BOOT = Path(__file__).parent
launcher = runpy.run_path("Tools/run-desktop.py")
pointer = runpy.run_path(str(BOOT / "check-pointer.py"))
graphics = runpy.run_path(str(BOOT / "graphics-reference.py"))
header = runpy.run_path(str(BOOT / "check-display.py"))["ppm_header"]
product = runpy.run_path("Tests/UEFI/product.py")
banner = product["banner"]


def line_matches(frame, text, x, y, ink="ffbd8c", width=640):
    glyphs = graphics["strike"](16)
    for char in text:
        for dy, bits in enumerate(glyphs[char]):
            for dx in range(8):
                offset = 3 * ((y + dy) * width + x + dx)
                color = bytes.fromhex(ink if bits & (128 >> dx) else "151619")
                if frame[offset:offset + 3] != color:
                    return False
        x += 8
    return True


def drive(directory, monitor, timeout, process, size):
    width, height = size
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
            send(*pointer["motion"]("abs", round(32767 * x / (width - 1)), round(32767 * y / (height - 1))),
                 pointer["button"]("left", down))

        def click(x, y):
            at(x, y, True)
            at(x, y, False)

        def drag(x, y, dx, dy):
            at(x, y, True)
            send(*pointer["motion"]("abs", round(32767 * (x + dx) / (width - 1)), round(32767 * (y + dy) / (height - 1))))
            at(x + dx, y + dy, False)

        def shot():
            path = directory / "scanout.ppm"
            execute("screendump", filename=str(path))
            frame = header(path.read_bytes())
            if not frame or frame[:2] != size:
                raise SystemExit("DESKTOP: wrong display size")
            # Like the EFI capture, QEMU's RGB dump can pad its rows to whole words.
            pixels = frame[2]
            row = width * 3
            if len(pixels) == row * height:
                return pixels
            stride = (row + 3) & ~3
            if len(pixels) != stride * height:
                raise SystemExit("DESKTOP: wrong scanout stride")
            return b"".join(pixels[i:i + row] for i in range(0, len(pixels), stride))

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
        if size != (640, 480):
            def pixel(frame, x, y):
                index = 3 * (y * width + x)
                return frame[index:index + 3]

            def wait_for(check, reason):
                while time.monotonic() < deadline and process.poll() is None:
                    image = shot()
                    if check(image):
                        return image
                    time.sleep(0.06)
                raise SystemExit(f"DESKTOP: {width}x{height} {reason}")

            # Find the active title from the scanout, independently of the placement algorithm.
            orange = bytes.fromhex("ff713e")
            initial = shot()
            offset = initial.find(orange, width * 38 * 3)
            if offset < 0 or offset % 3:
                raise SystemExit("DESKTOP: missing active title")
            top, left = divmod(offset // 3, width)
            end = left
            while end < width and pixel(initial, end, top) == orange:
                end += 1
            if end - left < 220:
                raise SystemExit("DESKTOP: clipped active title")
            command("about")
            lines = [banner, "Architecture: AArch64", "CPU cores: 2", "Memory: 256 MiB",
                     f"Display: {width}x{height}", "Graphics: VirtIO GPU", "Keyboard: VirtIO"]

            def summary(image):
                return (all(line_matches(image, line, left + 12, top + 72 + i * 18, width=width)
                            for i, line in enumerate(lines))
                        and line_matches(image, "someOS> ", left + 12, top + 198, ink="ff824e", width=width))

            image = wait_for(summary, "about did not print the complete boot summary and prompt")
            graphics["save_png"](image, directory / "about.png", width, height)
            send(*pointer["motion"]("abs", 32767, 32767))
            wait_for(lambda frame: frame[-3:] == bytes([8, 8, 8]), "tablet missed the last pixel")
            click(end - 39, top + 12)
            maximized = wait_for(lambda frame: pixel(frame, width - 15, 41) == orange
                                  and pixel(frame, width - 13, height - 61) == bytes.fromhex("151619"),
                                  "maximize did not reach the lower right corner")
            if size == (1280, 720):
                key("f6")
                wait("scene 2 focus 1")
                if shot() != maximized:
                    raise SystemExit("DESKTOP: maximized workspace changed after display recovery")
            click(width - 51, 52)
            wait_for(summary, "restore lost the summary")

            def shows(*lines):
                """Whether each line is on some row of the terminal, wherever it scrolled to."""
                return lambda image: all(any(line_matches(image, line, left + 12, y, width=width)
                                             for y in range(top + 36, height, 18)) for line in lines)

            # The catalog of the console, with the commands a window may not launch among them.
            command("help")
            wait_for(shows(*product["help_text"]().splitlines()), "help did not list the catalog")
            command("greet")
            wait_for(shows("Permission denied."), "a window launched a command that reads")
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


def boot(kernel, timeout, exceptions, size, *, rejected=False):
    interactive = size != (640, 480)
    name = f"{size[0]}x{size[1]}" if interactive else "session"
    directory = Path(kernel).parent / name
    mode = "desktop-check" if size in ((640, 480), (1280, 720)) else "desktop"
    print(f"DESKTOP: booting {name}", flush=True)
    directory.mkdir(exist_ok=True)
    monitor = os.path.relpath(directory / "q.sock")
    log = directory / "serial-raw.log"
    log.unlink(missing_ok=True)
    Path(monitor).unlink(missing_ok=True)
    flags = shlex.join(launcher["machine"](size)) + f" -qmp unix:{monitor},server=on,wait=off"
    flags += " -device virtio-keyboard-device -device virtio-tablet-device"
    process = subprocess.Popen(["sh", "Tests/Boot/boot-test.sh", "--expect", "pass", "--timeout", timeout,
                                "--qemu-arg", "-append", "--qemu-arg", f"graphics={mode}", kernel, directory],
                               env=dict(os.environ, QEMU_MACHINE_FLAGS=flags))
    try:
        if not rejected:
            drive(directory, monitor, timeout, process, size)
    except BaseException:
        process.terminate()
        raise
    finally:
        status = process.wait(timeout=int(timeout) + 10)
    serial = log.read_text()
    if rejected:
        if "desktop: display unavailable" not in serial or "both windows visible" in serial:
            raise SystemExit("DESKTOP: unsupported mode did not stop safely before client startup")
    elif interactive and ("Powering off" not in serial or "window closed 0" not in serial):
        raise SystemExit("DESKTOP: shutdown did not close the workspace")
    if not interactive and serial.count("foreground output ") != 2:
        raise SystemExit("DESKTOP: missing foreground output")
    if status or "port quiet, quotas, slots and pages returned" not in serial:
        raise SystemExit("DESKTOP: incomplete session or leaked resources")
    mode_flags = [] if interactive else ["--foreground"]
    subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--expect", "power-off", *mode_flags,
                    *exceptions, directory / "qemu.log"], check=True)


if __name__ == "__main__":
    for value in ("639x480", "640x479", "3841x1080", "800x2161", "800x600,foo", ""):
        try:
            launcher["resolution"](value)
        except ValueError:
            continue
        raise SystemExit(f"DESKTOP: accepted invalid mode {value!r}")
    capture = io.BytesIO()
    fitted = []
    ready = b"boot\nserver: both windows visible\r\n"
    serial = ready + b"both windows visible\nshutdown\n"
    launcher["relay"](io.BytesIO(serial), capture, lambda: fitted.append(capture.getvalue()))
    if fitted != [ready] or capture.getvalue() != serial:
        raise SystemExit("DESKTOP: launcher resized before the first frame or lost serial output")
    flags = launcher["machine"]((1280, 720), window=True)
    if flags[flags.index("-display") + 1] != "cocoa,zoom-to-fit=on" or "virtio-gpu-device,xres=1280,yres=720" not in flags:
        raise SystemExit("DESKTOP: wrong Cocoa or GPU launch options")
    # Bypass launch validation to exercise refusal by the actual display driver.
    boot(sys.argv[1], sys.argv[2], sys.argv[3:], (4096, 768), rejected=True)
    for value in ("1280x720", "1024x768", "1920x1080", "1001x701", "640x480", "3840x2160"):
        boot(sys.argv[1], sys.argv[2], sys.argv[3:], launcher["resolution"](value))
    print("DESKTOP: modes, terminal, input, window gestures, client retirement and display recovery verified")
