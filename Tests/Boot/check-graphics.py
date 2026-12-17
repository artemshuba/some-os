"""Exercise the focused graphics kernel on a null disk, with no permissible guest faults."""
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

DISPLAY = Path(__file__).with_name("check-display.py")
SHOWN = "domain compositor: showed frames 1 to 2, each run through one life of the display"
SUCCESS = "domain graphics: two frames acknowledged on one surface"
CLOSED = "domain graphics: presentation closed before acknowledgement"
RELEASED = "graphics: port quiet, quotas, slots and pages returned"
GPU = "-device virtio-gpu-device,xres=640,yres=480"


def check(path, destination):
    frame = runpy.run_path(str(DISPLAY))["ppm_header"](path.read_bytes())
    if not frame or frame[:2] != (640, 480) or len(frame[2]) != 640 * 480 * 3:
        raise SystemExit("GRAPHICS: unexpected screen dimensions")
    for x, y, color in [(580, 36, (245, 244, 239)), (600, 36, (0, 130, 123))]:
        offset = 3 * (640 * y + x)
        if tuple(frame[2][offset:offset + 3]) != color:
            raise SystemExit("GRAPHICS: wrong frame marker")

    reference = runpy.run_path(str(DISPLAY.with_name("graphics-reference.py")))
    sheet = reference["Sheet"]()
    sheet.draw()
    sheet.compare(frame[2])
    reference["save_png"](frame[2], destination)


def boot(kernel, timeout, exceptions, output, mode, flags, expected):
    directory = output / mode
    directory.mkdir()
    # QEMU limits Unix socket paths to 103 bytes on macOS, including in nested scratch trees.
    monitor = os.path.relpath(directory / "q.sock")
    shot = directory / "screen.ppm"
    capture = None
    if mode == "scene":
        flags = flags.replace("-monitor none", f"-monitor unix:{monitor},server=on,wait=off")
        capture = subprocess.Popen([sys.executable, "-I", DISPLAY, "capture", directory / "serial-raw.log",
                                    monitor, SHOWN, shot, timeout])
    try:
        subprocess.run(["sh", "Tests/Boot/boot-test.sh", "--expect", "pass", "--timeout", timeout,
                        "--qemu-arg", "-append", "--qemu-arg", "graphics=" + mode, kernel, directory],
                       env=dict(os.environ, QEMU_MACHINE_FLAGS=flags), check=True)
        subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--expect", "power-off",
                        *exceptions, directory / "qemu.log"], check=True)
        serial = (directory / "serial.log").read_text()
        if mode != "scene" and (SUCCESS in serial or "domain compositor: showed frames" in serial):
            raise SystemExit("GRAPHICS: false presentation success")
        for marker in expected:
            if marker not in serial:
                raise SystemExit(f"GRAPHICS: {mode} missing {marker}")
        if capture:
            if capture.wait(timeout=2):
                raise SystemExit("GRAPHICS: no capture")
            destination = output.parent / "screen.png"
            check(shot, destination)
            print("GRAPHICS: verified", destination.resolve())
    finally:
        if capture and capture.poll() is None:
            capture.kill()
            capture.wait()


def main(kernel, timeout, *exceptions):
    flags = os.environ["QEMU_MACHINE_FLAGS"]
    print("GRAPHICS:", flags)
    with tempfile.TemporaryDirectory(dir=Path(kernel).parent) as work:
        output = Path(work)
        boot(kernel, timeout, exceptions, output, "scene", flags,
             [SUCCESS, SHOWN, "domain display: showed 2 frames", RELEASED])
        boot(kernel, timeout, exceptions, output, "quota", flags, ["surface quota exhausted", RELEASED])
        boot(kernel, timeout, exceptions, output, "refused", flags.replace("640,yres=480", "800,yres=600"),
             ["shows only a 640x480 screen", CLOSED, RELEASED])
        boot(kernel, timeout, exceptions, output, "closed", flags, ["closed with frame 1 in hand", CLOSED, RELEASED])
        boot(kernel, timeout, exceptions, output, "absent", flags.replace(GPU, ""), ["graphics: no GPU"])


if __name__ == "__main__":
    main(*sys.argv[1:])
