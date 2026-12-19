"""Launch the same fixed-mode desktop as the QMP checks, with an optional Cocoa window fit."""
import argparse
import os
import re
import shlex
import signal
import subprocess
import sys


def resolution(value):
    if re.fullmatch(r"[0-9]{3,4}x[0-9]{3,4}", value):
        width, height = map(int, value.split("x"))
        if 640 <= width <= 3840 and 480 <= height <= 2160:
            return width, height
    raise ValueError("RESOLUTION must be WIDTHxHEIGHT between 640x480 and 3840x2160")


def machine(mode, window=False):
    width, height = mode
    flags = shlex.split(os.environ["QEMU_MACHINE_FLAGS"])
    flags[flags.index("-m") + 1] = "256M"
    gpu = next(i for i, flag in enumerate(flags) if flag.startswith("virtio-gpu-device,"))
    flags[gpu] = f"virtio-gpu-device,xres={width},yres={height}"
    if window:
        flags[flags.index("-display") + 1] = "cocoa,zoom-to-fit=on"
    return flags


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def relay(serial, output, fit):
    # Cocoa reports Retina backing dimensions to the GPU on resize. Let the guest
    # attach its startup surface before changing the window, and never refit on recovery.
    for line in serial:
        output.write(line)
        output.flush()
        if fit is not None and b"both windows visible" in line:
            fit()
            fit = None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kernel")
    parser.add_argument("helper")
    parser.add_argument("pointer", choices=("mouse", "tablet"))
    args = parser.parse_args()
    try:
        mode = resolution(os.environ.get("RESOLUTION", "1280x720"))
    except ValueError as error:
        parser.error(str(error))

    command = [os.environ["QEMU"], *machine(mode, window=True), "-serial", "stdio",
               "-device", "virtio-keyboard-device", "-device", f"virtio-{args.pointer}-device",
               "-kernel", args.kernel, "-append", "graphics=desktop"]
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    signal.signal(signal.SIGALRM, lambda *_: sys.exit(124))
    guest = subprocess.Popen(command, stdout=subprocess.PIPE)

    def fit():
        if guest.poll() is not None:
            return
        try:
            subprocess.run([args.helper, str(guest.pid), *map(str, mode)], timeout=6, check=True)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"Window sizing unavailable ({error}). Resize the QEMU window manually.", file=sys.stderr)

    try:
        signal.alarm(300)
        relay(guest.stdout, sys.stdout.buffer, fit)
        return guest.wait()
    finally:
        signal.alarm(0)
        stop(guest)


if __name__ == "__main__":
    sys.exit(main())
