"""Write a new, sparse QEMU disk. UEFI 2.11 chapters 5 and 13, Microsoft FAT specification 1.03."""
import argparse
import os
from pathlib import Path
import struct
import tempfile
import uuid
from zlib import crc32

# Volume.readKernel caps the complete file, including debug sections outside PT_LOAD.
MAX_KERNEL_BYTES = 16 << 20
SECTOR = 512
SECTORS = (1 << 30) // SECTOR
ESP = 2048
VOLUME = (64 << 20) // SECTOR
RESERVED = 32
# One 32-bit FAT entry per sector is an upper bound with one sector per cluster.
FAT = VOLUME * 4 // SECTOR
FIRST = RESERVED + 2 * FAT
CLUSTERS = VOLUME - FIRST
ESP_TYPE = uuid.UUID("c12a7328-f81f-11d2-ba4b-00a0c93ec93b")


def partitions(disk):
    """Write the protective MBR, reciprocal GPT headers and identical partition arrays."""
    mbr = bytearray(SECTOR)
    struct.pack_into("<B3sB3sII", mbr, 446, 0, bytes([0, 2, 0]), 0xee, b"\xff" * 3, 1, SECTORS - 1)
    mbr[510:] = b"\x55\xaa"
    disk.write(mbr)
    entries = bytearray(128 * 128)
    struct.pack_into("<16s16sQQQ72s", entries, 0, ESP_TYPE.bytes_le, uuid.uuid4().bytes_le,
                     ESP, ESP + VOLUME - 1, 0, "EFI System".encode("utf-16le"))
    identity = uuid.uuid4().bytes_le
    last = SECTORS - 1
    for current, other, start in ((1, last, 2), (last, 1, last - 32)):
        header = bytearray(struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0,
                                       current, other, 34, last - 33, identity, start, 128, 128, crc32(entries)))
        struct.pack_into("<I", header, 16, crc32(header))
        disk.seek(current * SECTOR)
        disk.write(header)
        disk.seek(start * SECTOR)
        disk.write(entries)


def entry(name, cluster, size=None):
    """An 8.3 directory entry, with a split 32-bit cluster number."""
    record = bytearray(32)
    struct.pack_into("<11sB", record, 0, name.encode("ascii"), 0x10 if size is None else 0x20)
    struct.pack_into("<H", record, 20, cluster >> 16)
    struct.pack_into("<HI", record, 26, cluster & 0xffff, size or 0)
    return record


def volume(disk, loader, kernel):
    """The root, EFI, EFI/BOOT and SOMEOS directories each occupy a single cluster."""
    def put(sector, data):
        disk.seek((ESP + sector) * SECTOR)
        disk.write(data)

    boot = bytearray(SECTOR)
    struct.pack_into("<3s8sHBHBHHBHHHII", boot, 0, b"\xeb\x58\x90", b"MSWIN4.1", SECTOR, 1,
                     RESERVED, 2, 0, 0, 0xf8, 0, 63, 255, ESP, VOLUME)
    struct.pack_into("<IHHIHH", boot, 36, FAT, 0, 0, 2, 1, 6)
    struct.pack_into("<BBBI11s8s", boot, 64, 0x80, 0, 0x29, 1, b"NO NAME    ", b"FAT32   ")
    boot[510:] = b"\x55\xaa"
    fat = bytearray(SECTOR * FAT)
    struct.pack_into("<6I", fat, 0, 0x0ffffff8, *([0x0fffffff] * 5))
    next_free = 6

    def file(name, data):
        nonlocal next_free
        count = (len(data) + SECTOR - 1) // SECTOR
        if not count or next_free + count > CLUSTERS + 2:
            raise ValueError(f"{name} is empty or too large")
        start = next_free
        next_free += count
        for cluster in range(start, next_free):
            link = cluster + 1 if cluster + 1 < next_free else 0x0fffffff
            struct.pack_into("<I", fat, cluster * 4, link)
        put(FIRST + start - 2, data)
        return entry(name, start, len(data))

    def folder(cluster, parent, child):
        put(FIRST + cluster - 2, entry(".          ", cluster) + entry("..         ", parent) + child)

    put(FIRST, entry("EFI        ", 3) + entry("SOMEOS     ", 5))
    folder(3, 0, entry("BOOT       ", 4))
    folder(4, 3, file("BOOTAA64EFI", loader))
    license_text = (Path(__file__).resolve().parents[1] / "Fonts/Terminus/OFL.txt").read_bytes()
    folder(5, 0, file("KERNEL  ELF", kernel) + file("OFL     TXT", license_text))
    put(RESERVED, fat)
    put(RESERVED + FAT, fat)
    info = bytearray(SECTOR)
    struct.pack_into("<I", info, 0, 0x41615252)
    struct.pack_into("<III", info, 484, 0x61417272, CLUSTERS + 2 - next_free,
                     next_free if next_free < CLUSTERS + 2 else 0xffffffff)
    struct.pack_into("<I", info, 508, 0xaa550000)
    for start in (0, 6):
        put(start, boot)
        put(start + 1, info)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("loader", "kernel", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    with args.kernel.open("rb") as source:
        kernel = source.read(MAX_KERNEL_BYTES + 1)
    if not kernel or len(kernel) > MAX_KERNEL_BYTES:
        parser.error("kernel file must be nonempty and at most 16 MiB")

    with tempfile.TemporaryDirectory(dir=args.output.parent) as temp:
        path = Path(temp) / "image"
        with path.open("xb") as disk:
            disk.truncate(SECTORS * SECTOR)
            partitions(disk)
            volume(disk, args.loader.read_bytes(), kernel)
        # Publish exactly once. Even a concurrent creator or a dangling symlink wins.
        try:
            os.link(path, args.output)
        except FileExistsError:
            parser.error(f"{args.output} already exists. Move it before building a new image.")


if __name__ == "__main__":
    main()
