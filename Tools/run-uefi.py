"""Boot the current someOS kernel on a disposable disk with fresh firmware variables."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

FIRMWARE = Path("/opt/homebrew/share/qemu")

# Where the guest serves its web site; the host forwards a port of its loopback interface alone to it.
GUEST_SITE_PORT = 8080

# Where the guest takes a new site, when it has a store for one.
GUEST_PUBLISHER_PORT = 8081
HOST = "127.0.0.1"


def machine(root, disk, ram, *, serial, monitor, writable=False, keyboard=False, window=False, resolution=(1280, 720),
            site_port=None, publisher_port=None, data=None, data_first=False, data_writable=True):
    """The same board and EFI variable template for interactive boots and integration tests.

    With `site_port`, it has a network card on QEMU's user network, which reaches nothing outside and forwards
    that port of the host's loopback interface to the guest's web site, and `publisher_port` to the publisher of the
    site. `data` is the image of a second disk,
    attached after the boot disk unless `data_first` is true.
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
    if site_port is not None:
        forwards = [(site_port, GUEST_SITE_PORT)]
        if publisher_port is not None:
            forwards.append((publisher_port, GUEST_PUBLISHER_PORT))
        rules = "".join(f",hostfwd=tcp:{HOST}:{port}-:{guest}" for port, guest in forwards)
        cmd.extend(["-netdev", f"user,id=net,restrict=on,ipv6=off{rules}",
                    "-device", "virtio-net-device,netdev=net"])
    return cmd


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("loader")
    parser.add_argument("kernel")
    parser.add_argument("--keyboard", action="store_true", help="capture keys in the QEMU window")
    parser.add_argument("--resolution", default=os.environ.get("RESOLUTION", "1280x720"), help="initial scanout in WIDTHxHEIGHT pixels")
    parser.add_argument("--site-port", type=int, default=GUEST_SITE_PORT,
                        help="the host's loopback port for the web site")
    parser.add_argument("--publisher-port", type=int, default=GUEST_PUBLISHER_PORT,
                        help="the host's loopback port for publishing the site, open only with a data disk")
    parser.add_argument("--no-network", action="store_true", help="boot without a network card")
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
        site_port = None if args.no_network else args.site_port
        # Anyone on this host who reaches the port may publish: without a disk there is nowhere to.
        publisher_port = args.publisher_port if site_port is not None and args.data_disk else None
        cmd = machine(root, disk, 256, serial="chardev:console", monitor="none", keyboard=args.keyboard,
                      window=args.keyboard, resolution=(width, height), site_port=site_port,
                      publisher_port=publisher_port, data=args.data_disk and args.data_disk.resolve())
        # Without signal=off QEMU takes Ctrl+C for itself and quits. It belongs to the guest's program.
        cmd.extend(["-chardev", "stdio,id=console,signal=off"])
        if args.keyboard:
            print("Type in the QEMU window. Serial output is mirrored here.", flush=True)
        if site_port is not None:
            print(f"The site is at http://{HOST}:{site_port}/ once the guest says it is online.", flush=True)
        if publisher_port is not None:
            print(f"`make publish-site` sends Site/ to port {publisher_port}, for the store of the data disk.", flush=True)
        return subprocess.call(cmd, cwd=root)


if __name__ == "__main__":
    sys.exit(main())
