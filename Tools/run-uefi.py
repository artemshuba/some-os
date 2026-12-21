"""Boot the current someOS kernel on a disposable disk with fresh firmware variables."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

FIRMWARE = Path("/opt/homebrew/share/qemu")


def machine(root, disk, ram, *, serial, monitor, writable=False, keyboard=False, window=False, resolution=(1280, 720),
            data=None, data_first=False, data_writable=True):
    """The same board and EFI variable template for interactive boots and integration tests.

    `data` is the image of a second disk, attached after the boot disk unless `data_first` is true.
    """
    shutil.copyfile(FIRMWARE / "edk2-arm-vars.fd", root / "vars.fd")
    cmd = [
        "qemu-system-aarch64", "-machine", "virt,gic-version=2,acpi=off",
        "-cpu", "cortex-a72", "-accel", "tcg,thread=single", "-smp", "2", "-m", f"{ram}M",
        "-display", "cocoa,zoom-to-fit=on" if window else "none", "-monitor", monitor, "-serial", serial, "-net", "none",
        "-global", "virtio-mmio.force-legacy=false",
        "-drive", f"if=pflash,unit=0,format=raw,readonly=on,file={FIRMWARE}/edk2-aarch64-code.fd",
        "-drive", "if=pflash,unit=1,format=raw,file=vars.fd",
        "-drive", f"file={disk},format=raw,readonly={'off' if writable else 'on'},if=none,id=esp",
        "-device", "virtio-rng-device",
    ]
    disks = ["-device", "virtio-blk-device,drive=esp"]
    if data:
        # A comma in the path would start another of the drive's options.
        path = str(data).replace(",", ",,")
        cmd.extend(["-drive", f"file={path},format=raw,readonly={'off' if data_writable else 'on'},if=none,id=data"])
        second = ["-device", "virtio-blk-device,drive=data"]
        disks = second + disks if data_first else disks + second
    cmd.extend([*disks, "-no-reboot"])
    if resolution:
        width, height = resolution
        cmd.extend(["-device", f"virtio-gpu-device,xres={width},yres={height}"])
    if keyboard:
        cmd.extend(["-device", "virtio-keyboard-device"])
    return cmd


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("loader")
    parser.add_argument("kernel")
    parser.add_argument("--keyboard", action="store_true", help="capture keys in the QEMU window")
    parser.add_argument("--resolution", default=os.environ.get("RESOLUTION", "1280x720"), help="initial scanout in WIDTHxHEIGHT pixels")
    parser.add_argument("--data-disk", type=Path, help="raw image of a second disk, which stays yours")
    args = parser.parse_args()
    if args.data_disk and not args.data_disk.is_file():
        parser.error(f"no disk image {args.data_disk}")
    try:
        width, height = map(int, args.resolution.split("x"))
        if not (640 <= width <= 3840 and 480 <= height <= 2160):
            raise ValueError
    except ValueError:
        parser.error("resolution must be WIDTHxHEIGHT between 640x480 and 3840x2160")
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", args.loader, args.kernel, disk], check=True)
        cmd = machine(root, disk, 256, serial="chardev:console", monitor="none", keyboard=args.keyboard,
                      window=args.keyboard, resolution=(width, height),
                      data=args.data_disk and args.data_disk.resolve())
        # Without signal=off QEMU takes Ctrl+C for itself and quits. It belongs to the guest's program.
        cmd.extend(["-chardev", "stdio,id=console,signal=off"])
        if args.keyboard:
            print("Type in the QEMU window. Serial output is mirrored here.", flush=True)
        return subprocess.call(cmd, cwd=root)


if __name__ == "__main__":
    sys.exit(main())
