"""Compare six fenced outputs against clean hosted renders and capture the moved scanout."""
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys

DISPLAY = Path(__file__).with_name("check-display.py")
MOVED = "domain postcard: moved without raster, holding frame"
FRAME = 640 * 480 * 4
IMAGE = 320 * 240 * 4


def check_serial(directory, animated):
    serial = (directory / "serial.log").read_text()
    shown = 5
    if animated:
        if serial.count("empty motion barrier refused") != 1:
            raise SystemExit("MOTION: empty barrier acknowledged without a frame")
        report = runpy.run_path(str(DISPLAY.with_name("motion-metrics.py")))["report"]
        report((directory.parent / "timing.txt").read_text(), guest=False)
        shown += report(serial, guest=True) - 2
    for marker in [
        "short and foreign refused, both returned", "replaced 1 before presentation", MOVED,
        "survivor moved after disconnect", "showed 1 frames, and faults on purpose", f"domain display: showed {shown} frames",
        "graphics: port quiet, quotas, slots and pages returned",
    ]:
        if serial.count(marker) != 1:
            raise SystemExit(f"LAYERS: missing or repeated {marker}")
    if sorted(re.findall(r"client (\d+) raster (\d+) bytes", serial)) != [("0", str(IMAGE)), ("1", str(IMAGE))]:
        raise SystemExit("LAYERS: unexpected client raster work")
    passes = re.findall(r"domain layers: pass (.+?) copy (\d+) transfer (\d+) life (\d+)", serial)
    expected = (directory.parent / "frames.txt").read_text().splitlines()
    if len(passes) != 6 or len(expected) != 6:
        raise SystemExit("LAYERS: unexpected frame count")
    for number, (actual, copied, transferred, life) in enumerate(passes, 1):
        # Motion has different previous bounds. Its resting frame must have the same digest.
        same = actual == expected[number - 1]
        if animated and number in (4, 6):
            same = actual.split()[-1] == expected[number - 1].split()[-1]
        if not same:
            raise SystemExit(f"LAYERS: pass {number} differs from hosted frame {expected[number - 1]}")
        area = int(actual.split()[1])
        if (area == FRAME // 4) != (number <= 2) or not 0 < area <= FRAME // 4:
            raise SystemExit("LAYERS: unexpected damage")
        if int(copied) != (IMAGE if number in (1, 3) else 0) or int(transferred) != FRAME:
            raise SystemExit("LAYERS: wrong copy or transfer volume")
        if int(life) != (1 if number == 1 else 2):
            raise SystemExit("LAYERS: missing restart")


def compare(shot):
    output = shot.parent.parent
    frame = runpy.run_path(str(DISPLAY))["ppm_header"](shot.read_bytes())
    if not frame or frame[:2] != (640, 480):
        raise SystemExit("LAYERS: wrong scanout size")
    pixels = (output / "moved.bgrx").read_bytes()
    if len(pixels) != FRAME or any(pixels[3::4]):
        raise SystemExit("LAYERS: invalid hosted image")
    rgb = bytearray(640 * 480 * 3)
    rgb[0::3], rgb[1::3], rgb[2::3] = pixels[2::4], pixels[1::4], pixels[0::4]
    if frame[2] != rgb:
        raise SystemExit("LAYERS: scanout differs from the common scene")
    save = runpy.run_path(str(DISPLAY.with_name("graphics-reference.py")))["save_png"]
    save(frame[2], output / "layers.png")
    print("LAYERS: six frames verified, scanout matches", (output / "layers.png").resolve())


def main(kernel, timeout, *exceptions):
    for mode in ("layers", "motion"):
        boot(kernel, timeout, exceptions, mode)


def boot(kernel, timeout, exceptions, mode):
    directory = Path(kernel).parent / mode
    directory.mkdir(exist_ok=True)
    monitor = os.path.relpath(directory / "q.sock")
    shot = directory / "screen.ppm"
    log = directory / "serial-raw.log"
    for path in [log, shot, Path(monitor)]:
        path.unlink(missing_ok=True)
    flags = os.environ["QEMU_MACHINE_FLAGS"].replace("-monitor none", f"-monitor unix:{monitor},server=on,wait=off")
    capture = subprocess.Popen([sys.executable, "-I", DISPLAY, "capture", log, monitor, MOVED, shot, timeout])
    try:
        subprocess.run(["sh", "Tests/Boot/boot-test.sh", "--expect", "pass", "--timeout", timeout,
                        "--qemu-arg", "-append", "--qemu-arg", "graphics=" + mode, kernel, directory],
                       env=dict(os.environ, QEMU_MACHINE_FLAGS=flags), check=True)
        subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--expect", "power-off",
                        "--domain-faults", "1", *exceptions, directory / "qemu.log"], check=True)
        check_serial(directory, mode == "motion")
        if capture.wait(timeout=2):
            raise SystemExit("LAYERS: no capture")
        compare(shot)
    finally:
        if capture.poll() is None:
            capture.kill()
            capture.wait()


if __name__ == "__main__":
    main(*sys.argv[1:])
