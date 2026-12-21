"""Boot the product with a second disk and require that it finds that one, and never the disk it came from.

Usage: data-disk.py <loader directory> <kernel> <image of an empty store>

The image is the one `StoreImageTests.anEmptyStore` writes: a store after the first mebibyte of a disk. Here it
takes the whole disk, as a data disk's does.
"""
import os
from pathlib import Path
import re
import runpy
import socket
import subprocess
import sys
import tempfile

product = runpy.run_path("Tests/UEFI/product.py")
fixture = product["fixture"]
check = fixture["check"]
name = product["name"]
prompt = product["prompt"]

# `SimulatedDisk.firstBlock` blocks of 4 KiB lie before the store in the image.
STORE_OFFSET = 256 * 4096
MEBIBYTE = 1 << 20

VIRTIO = re.compile(rf"^{name}: virtio: .*block at (\S+), gpu at .*, boot disk at (\S+)$", re.M)


def zeroed(path, _):
    with path.open("wb") as file:
        file.truncate(4 * MEBIBYTE)


def marked(path, _):
    """A disk a store may be made on, which the product must not do."""
    subprocess.run([sys.executable, "-I", "Tools/disk-image.py", "whole", path, "4M"], check=True)


def stored(path, image):
    path.write_bytes(image.read_bytes()[STORE_OFFSET:])


def run(cmd, root):
    """The boot's output up to the prompt, once the guest has powered off by itself."""
    transcript = bytearray()
    with subprocess.Popen(cmd, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as vm:
        try:
            with product["connect"](vm, root / "serial") as port:
                port.settimeout(45)
                while prompt.encode() not in transcript:
                    try:
                        chunk = port.recv(8192)
                    except socket.timeout:
                        chunk = b""
                    check(chunk, f"no prompt: {transcript[-1500:]!r}")
                    transcript.extend(chunk)
                port.sendall(b"shutdown\r")
                while port.recv(8192):
                    pass
            check(vm.wait(timeout=8) == 0, "QEMU failed")
        finally:
            if vm.poll() is None:
                vm.kill()
                vm.wait()
    return transcript.decode(errors="replace").replace("\r\n", "\n")


def boot(out, kernel, image, make, *, variant="normal", **placement):
    """Boots with the disk `make` writes; returns the row about it and both disks' addresses."""
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk, data = root / "boot.img", root / "data.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", out / variant / "BOOTAA64.EFI", kernel, disk],
                       check=True)
        make(data, image)
        before = [fixture["digest"](path) for path in (disk, data)]
        cmd = fixture["machine"](root, disk, 128, serial="unix:serial,server=on,wait=on", monitor="none",
                                 writable=True, resolution=None, data=data, **placement)
        log = run(cmd, root)
        check("PANIC:" not in log, log[-1500:])
        check(before == [fixture["digest"](path) for path in (disk, data)], "data disk: the boot changed one")
        found = VIRTIO.search(log)
        check(found, f"no virtio line: {log[-3000:]}")
        row = re.search(r"^Data disk: (.*)$", log, re.M)
        return row and row[1], found[1], found[2], log


def main():
    out, kernel, image = map(Path, sys.argv[1:])
    size = (os.path.getsize(image) - STORE_OFFSET) // MEBIBYTE
    whole = f"Store, {size} MiB"
    places = []
    for title, make, expected, options in (
        ("zeros", zeroed, "No store", {}),
        ("a new disk's mark", marked, "No store", {}),
        ("a store that may not be written", stored, "Unusable", {"data_writable": False}),
        ("a store after the boot disk", stored, whole, {}),
        ("a store before the boot disk", stored, whole, {"data_first": True}),
    ):
        print(f"data disk: {title}", flush=True)
        row, data, boot_disk, log = boot(out, kernel, image, make, **options)
        check(data != boot_disk, f"data disk: granted the boot disk, at {data}")
        check("none" not in (data, boot_disk), f"disks at {data} and {boot_disk}: {log[-2500:]}")
        check(row == expected, f"the summary says {row!r}, not {expected!r}: {log[-2500:]}")
        places.append((data, boot_disk))
    # The two disks changed places on the bus, and only the loader can have told the kernel.
    check(places[-1] == places[-2][::-1], f"the order of the disks: {places[-2:]}")

    print("data disk: a loader that cannot name its disk", flush=True)
    row, data, boot_disk, _ = boot(out, kernel, image, stored, variant="UNNAMED_DISK")
    check(data == "none", f"data disk: granted one beside an unnamed boot disk, at {data}")
    check((row, boot_disk) == (None, "none"), f"the boot disk at {boot_disk}, and the summary says {row!r}")
    print("data disk: found, left as it was, and never the boot disk")


if __name__ == "__main__":
    main()
