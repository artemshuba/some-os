"""Cold boot each image without -kernel. No mutable disk or variable store is shared."""
import hashlib
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import uuid
from zlib import crc32

FIRMWARE = Path("/opt/homebrew/share/qemu")
SYSTEM_NAME = subprocess.check_output(["sh", "Tools/system-name.sh"], text=True).strip()
APPLICATION = f"{SYSTEM_NAME}: Swift UEFI loader"
LOADED = "loader: ELF loaded, preparing final memory map"
PASS = f"{SYSTEM_NAME}: UEFI HANDOFF PASS"
EXPECTED = [APPLICATION, LOADED, "fixture: entry EL1, DAIF masked, MMU and caches off",
            "fixture: shared page and zero fill verified", "fixture: FDT and EFI map verified", PASS]


def check(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def verify(disk, loader, kernel):
    """Read both GPTs, the BPB and both FATs independently. Follow the actual chains by name."""
    with disk.open("rb") as stream:
        def read(at, count):
            stream.seek(at)
            data = stream.read(count)
            check(len(data) == count, "short image")
            return data

        def sector(n):
            return read(n * 512, 512)

        last = disk.stat().st_size // 512 - 1
        check(last == (1 << 21) - 1 and sector(0)[450] == 0xee and sector(0)[510:] == b"\x55\xaa", "MBR")
        tables = []
        for here, other in ((1, last), (last, 1)):
            header = bytearray(sector(here)[:92])
            signature, revision, size, crc, _, current, backup, low, high, guid, start, count, stride, expected = \
                struct.unpack("<8sIIIIQQQQ16sQIII", header)
            header[16:20] = bytes(4)
            check(signature == b"EFI PART" and revision == 65536 and size == 92 and crc32(header) == crc, "GPT header")
            check((current, backup, low, high) == (here, other, 34, last - 33), "GPT range")
            check((start, count, stride) == (2 if here == 1 else last - 32, 128, 128), "GPT array")
            entries = read(start * 512, count * stride)
            check(crc32(entries) == expected and not any(entries[128:]), "GPT entries")
            tables.append((guid, entries))
        check(tables[0] == tables[1], "divergent GPT")
        check(str(uuid.UUID(bytes_le=entries[:16])) == "c12a7328-f81f-11d2-ba4b-00a0c93ec93b", "ESP type")
        esp, end = struct.unpack_from("<QQ", entries, 32)
        check((esp, end) == (2048, 133119), "ESP extent")
        boot = sector(esp)
        bps, spc, reserved, fats = struct.unpack_from("<HBHB", boot, 11)
        sectors, fat_size, _, root, info, backup = struct.unpack_from("<IIIIHH", boot, 32)
        check(boot == sector(esp + backup) and boot[510:] == b"\x55\xaa", "FAT boot records")
        check(sector(esp + info) == sector(esp + backup + info), "FSInfo")
        check((bps, spc, fats, sectors) == (512, 1, 2, end - esp + 1), "FAT geometry")
        table = read((esp + reserved) * bps, fat_size * bps)
        check(table == read((esp + reserved + fat_size) * bps, len(table)), "FAT copies")
        data = esp + reserved + fats * fat_size
        check(end - data + 1 >= 65525, "too few FAT32 clusters")

        def find(parent, name):
            at = (data + parent - 2) * bps
            directory = read(at, bps)
            for i in range(0, bps, 32):
                if directory[i:i + 11] == name:
                    high, _, low, size = struct.unpack_from("<H4sHI", directory, i + 20)
                    return at + i, high << 16 | low, size
            raise RuntimeError("no entry " + repr(name))

        used = set()

        def extract(record, path):
            at, current, size = record
            contents = bytearray()
            while current < 0x0ffffff8:
                check(2 <= current <= end - data + 2 and current not in used, "bad FAT chain")
                used.add(current)
                contents.extend(sector(data + current - 2))
                current, = struct.unpack_from("<I", table, current * 4)
            check(len(contents) - bps < size <= len(contents) and contents[:size] == path.read_bytes(), "file contents")
            return at

        efi = find(root, b"EFI        ")[1]
        directory = find(efi, b"BOOT       ")[1]
        system = find(root, b"SOMEOS     ")[1]
        return (extract(find(directory, b"BOOTAA64EFI"), loader),
                extract(find(system, b"KERNEL  ELF"), kernel))


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.digest()


def missing_loader(log):
    return any('failed to load Boot0001 "UEFI Misc Device"' in line and line.endswith(": Not Found")
               for line in log.splitlines())


def inspect_tree(vm, root, ram, layout):
    """The guest has issued SYSTEM_OFF. Read the actual bytes at the fixture's linker symbols."""
    tree, extent = layout["DEVICE_TREE_BASE"], layout["HEADER_OFFSET"]
    command = f"info status\npmemsave 0x{tree:x} 0x{extent:x} tree.dtb\nquit\n"
    report = vm.communicate(command.encode(), timeout=6)[0].decode()
    check("paused (shutdown)" in report, report[-1200:])
    path = root / "tree.dtb"

    def property_of(node, key, kind="s"):
        return subprocess.check_output(["fdtget", "-t", kind, path, node, key], text=True).strip()

    cells = property_of("/memory@40000000", "reg", "x")
    check([int(cell, 16) for cell in cells.split()] == [0, tree, 0, ram << 20], cells)
    check(property_of("/psci", "method") == "hvc", "wrong PSCI conduit")
    for node, binding in (("/pl011@9000000", "arm,pl011"), ("/timer", "arm,armv8-timer"),
                          ("/intc@8000000", "arm,cortex-a15-gic"), ("/virtio_mmio@a000000", "virtio,mmio")):
        check(binding in property_of(node, "compatible").split(), node)
    print(f"Verified the copied FDT after shutdown ({ram} MiB)", flush=True)


def boot(disk, ram, outcome, layout=None, *, writable=False):
    """Normal cases require a clean PSCI shutdown. Refusals require their exact marker."""
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        serial = root / "serial"
        serial.touch()
        shutil.copyfile(FIRMWARE / "edk2-arm-vars.fd", root / "vars.fd")
        cmd = [
            "qemu-system-aarch64", "-machine", "virt,gic-version=2,acpi=off",
            "-cpu", "cortex-a72", "-accel", "tcg,thread=single", "-smp", "2", "-m", f"{ram}M",
            "-display", "none", "-monitor", "stdio", "-serial", "file:serial", "-net", "none",
            "-global", "virtio-mmio.force-legacy=false",
            "-drive", f"if=pflash,unit=0,format=raw,readonly=on,file={FIRMWARE}/edk2-aarch64-code.fd",
            "-drive", "if=pflash,unit=1,format=raw,file=vars.fd",
            "-drive", f"file={disk},format=raw,readonly={'off' if writable else 'on'},if=none,id=esp",
            "-device", "virtio-rng-device", "-device", "virtio-blk-device,drive=esp",
            "-device", "virtio-gpu-device,xres=640,yres=480", "-no-reboot",
        ]
        if layout is not None:
            cmd.append("-no-shutdown")
        with subprocess.Popen(cmd, cwd=work, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as vm:
            try:
                stopped = False
                end = time.monotonic() + 40
                while vm.poll() is None:
                    log = serial.read_text(errors="replace")
                    check(time.monotonic() < end, "QEMU deadline\n" + log[-2000:])
                    if layout is not None and PASS in log.splitlines():
                        time.sleep(0.2)
                        inspect_tree(vm, root, ram, layout)
                        stopped = True
                        break
                    if outcome == "stop" and LOADED in log:
                        time.sleep(1)
                        registers = vm.communicate(b"stop\ninfo registers\nquit\n", timeout=5)[0].decode()
                        values = {k: int(v, 16) for k, v in re.findall(r"(PC|X\d+)=\s*([0-9a-fA-F]+)", registers)}
                        check(values.get("X00") == 3 and values.get("X15") == 0x534f
                              and "PC" in values and values["PC"] == values.get("X16"), registers[-2500:])
                        stopped = True
                        break
                    if outcome.startswith("loader:") and outcome in log.splitlines():
                        vm.communicate(b"quit\n", timeout=5)
                        break
                    if outcome == "no application" and missing_loader(log):
                        vm.communicate(b"quit\n", timeout=5)
                        break
                    time.sleep(0.1)
                log = serial.read_text(errors="replace")
                check(vm.returncode == 0 and (layout is None or stopped), log[-1800:])
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()

    lines = log.splitlines()
    if outcome == "no application":
        check(APPLICATION not in log and missing_loader(log), log[:1600])
    elif outcome == "stop":
        check(stopped and LOADED in lines and "fixture:" not in log, log[:1600])
    elif outcome == PASS:
        relevant = [line for line in lines if line.startswith((f"{SYSTEM_NAME}:", "fixture:", "loader:"))]
        check([line for line in relevant if line != "loader: guards intact"] == EXPECTED, log[-1800:])
        print("\n".join(relevant), flush=True)
    else:
        check(APPLICATION in lines and outcome in lines and PASS not in log, log[:1600])
        if outcome.startswith("loader:"):
            final_map = outcome == "loader: final memory map refused"
            check((LOADED in lines) == final_map and "fixture:" not in log, log[:1600])
    return log


def check_kernel_size(root, loader, fixture):
    """ELF debug data counts toward the 16 MiB file limit, independent of PT_LOAD sizes."""
    kernel = root / "limit.elf"
    image = root / "limit.img"
    with kernel.open("wb") as stream:
        stream.write(fixture.read_bytes())
        stream.truncate(16 << 20)

    command = [sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, image]
    subprocess.run(command, check=True)
    verify(image, loader, kernel)
    print("Testing the 16 MiB kernel file limit", flush=True)
    boot(image, 128, PASS)

    with kernel.open("ab") as stream:
        stream.write(b"\0")
    oversized = root / "oversized.img"
    result = subprocess.run(command[:-1] + [oversized], capture_output=True)
    check(result.returncode != 0 and b"16 MiB" in result.stderr and not oversized.exists(),
          "published an image with an oversized kernel")


def main():
    mode, directory, *extra = sys.argv[1:]
    out = Path(directory).resolve()
    fixture = out / "kernel.elf"
    normal = out / "normal" / "BOOTAA64.EFI"
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)

        def create(name, loader=normal, kernel=fixture):
            image = root / (name + ".img")
            subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, image], check=True)
            return image

        if mode == "direct":
            kernel, = extra
            direct = Path(kernel)
            disk = create("direct", kernel=direct)
            verify(disk, normal, direct)
            boot(disk, 128, "loader: incompatible kernel")
            print(f"UEFI refused the direct kernel ({direct.stat().st_size} bytes) before handoff")
            return

        disk = create(SYSTEM_NAME)
        files = verify(disk, normal, fixture)
        if mode == "run":
            boot(disk, 128, PASS)
            return

        layout = {}
        for line in (out / "fixture.nm").read_text().splitlines():
            fields = line.split()
            if len(fields) == 3 and fields[1] == "A":
                layout[fields[2]] = int(fields[0], 16)
        before = digest(disk)
        result = subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", normal, fixture, disk],
                                capture_output=True)
        check(result.returncode != 0 and b"already exists" in result.stderr, "overwrite allowed")
        for ram in (128, 256):
            print(f"Fresh UEFI boot, {ram} MiB", flush=True)
            # Only this disposable image is writable. Compare every byte after each shutdown.
            boot(disk, ram, PASS, layout, writable=ram == 256)
            check(digest(disk) == before, "disk changed")
            print("Disk unchanged", "writable" if ram == 256 else "read-only", flush=True)

        check_kernel_size(root, normal, fixture)
        for index, expected in enumerate(("no application", "loader: kernel missing or unreadable")):
            print("Testing", expected, flush=True)
            image = create("missing" + str(index))
            with image.open("r+b") as stream:
                stream.seek(files[index])
                stream.write(b"\xe5")
            boot(image, 128, expected)

        data = bytearray(fixture.read_bytes())
        # The ELF note owner belongs to the handoff ABI, independent of the display name.
        note = struct.pack("<III8s", 7, 12, 1, b"someOS")
        version = data.index(note) + len(note)
        for name, offset in (("abi", version), ("missing note", 56)):
            print("Testing incompatible ELF", name, flush=True)
            changed = bytearray(data)
            changed[offset] = 2 if name == "abi" else 3
            path = root / (name + ".elf")
            path.write_bytes(changed)
            boot(create(name, kernel=path), 128, "loader: incompatible kernel")

        for variant, expected in (("DIRTY", PASS), ("SKIP_ZERO", "fixture: bad image"),
                                  ("BAD_HEADER", "fixture: bad handoff"), ("BUSY", "loader: memory busy"),
                                  ("SMALL_MAP", "loader: final memory map refused"),
                                  ("SMALL_TREE", "loader: invalid firmware map or tree"),
                                  ("STALE", PASS), ("ALWAYS_STALE", "stop")):
            print("Testing", variant, flush=True)
            log = boot(create(variant, out / variant / normal.name), 128, expected)
            if variant == "DIRTY":
                check("loader: guards intact" in log, "no guard check")
        print("UEFI tests passed")


if __name__ == "__main__":
    main()
