"""Boot the current someOS kernel on a disposable disk with fresh firmware variables."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

FIRMWARE = Path("/opt/homebrew/share/qemu")


def machine(root, disk, ram, *, serial, monitor, writable=False):
    """The same board and EFI variable template for interactive boots and integration tests."""
    shutil.copyfile(FIRMWARE / "edk2-arm-vars.fd", root / "vars.fd")
    cmd = [
        "qemu-system-aarch64", "-machine", "virt,gic-version=2,acpi=off",
        "-cpu", "cortex-a72", "-accel", "tcg,thread=single", "-smp", "2", "-m", f"{ram}M",
        "-display", "none", "-monitor", monitor, "-serial", serial, "-net", "none",
        "-global", "virtio-mmio.force-legacy=false",
        "-drive", f"if=pflash,unit=0,format=raw,readonly=on,file={FIRMWARE}/edk2-aarch64-code.fd",
        "-drive", "if=pflash,unit=1,format=raw,file=vars.fd",
        "-drive", f"file={disk},format=raw,readonly={'off' if writable else 'on'},if=none,id=esp",
        "-device", "virtio-rng-device", "-device", "virtio-blk-device,drive=esp",
        "-device", "virtio-gpu-device,xres=640,yres=480", "-no-reboot",
    ]
    return cmd


def main():
    loader, kernel = sys.argv[1:]
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        cmd = machine(root, disk, 128, serial="stdio", monitor="none")
        return subprocess.call(cmd, cwd=root)


if __name__ == "__main__":
    sys.exit(main())
