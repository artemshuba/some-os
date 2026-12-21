"""Relink the actual direct and firmware kernels with padding in specific sections."""
from pathlib import Path
import re
import runpy
import struct
import subprocess
import sys
import tempfile

product = runpy.run_path("Tests/UEFI/product.py")
check = product["check"]
page = 4096
leaf = 512 * page
slot = 2 * leaf


def symbols(text):
    return {name: int(value, 16) for value, _, name in
            (line.split() for line in text.splitlines() if len(line.split()) == 3)}


def boot_efi(kernel, *, incompatible=False):
    loader = Path("build/uefi")
    board = symbols((loader / "fixture.nm").read_text())
    check(board["SLOT_END"] - board["KERNEL_BASE"] == slot, "incorrect loader reservation")
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader / "normal/BOOTAA64.EFI",
                        kernel, disk], check=True)
        if incompatible:
            product["fixture"]["boot"](disk, 128, "loader: incompatible kernel")
        else:
            product["boot"](root, disk, board, 128)


def main():
    profile, make, original, nm, script, *linker = sys.argv[1:]
    check(profile in ("direct", "efi"), "unknown boot profile")
    original = Path(original)
    out = original.parent / "image-extent"
    out.mkdir(exist_ok=True)
    layout = Path(script).read_text()

    def inspect(kernel):
        return symbols(subprocess.check_output([nm, kernel], text=True))

    def link(name, text, failure=None):
        target = out / (name + ".elf")
        source = out / (name + ".ld")
        source.write_text(text)
        result = subprocess.run([*linker, "-T", source, "-o", target], capture_output=True, text=True)
        if failure:
            check(result.returncode != 0, "linker accepted " + name)
            check(failure in result.stderr, result.stderr)
            print(f"{profile}: refused {name} ({failure})", flush=True)
        else:
            check(result.returncode == 0, result.stderr)
            return target

    normal = inspect(original)
    base = normal["__kernel_start"]
    size = normal["__kernel_end"] - base
    check(0 < size < leaf, "need a kernel smaller than one leaf for these fixtures")
    check(normal["IMAGE_SLOT_SIZE"] == slot, "incorrect kernel reservation")

    def pad_bss(total):
        anchor = "KEEP(*(.bss_last_probe))"
        return layout.replace(anchor, f". += {total - size}; {anchor}")

    # Keep the same input sections and put executable instructions on the second leaf.
    code_padding = base + leaf + page - normal["__text_end"]
    anchor = "KEEP(*(.text.compiler_runtime))"
    code = layout.replace(anchor, f". += {code_padding}; {anchor}")
    data = pad_bss(slot)
    link("oversize", pad_bss(slot + page), "image exceeds reservation")
    link("short-pool", re.sub(r"BOOT_TABLE_COUNT = [^;]+;", "BOOT_TABLE_COUNT = 6;", data),
         "insufficient boot tables for image and early console")
    link("overlap", layout.replace("DEVICE_TREE_BASE + DEVICE_TREE_RESERVE;", "KERNEL_BASE + PAGE_SIZE;"),
         "window must end at or below the image")

    # Put the last guard exactly at the start of the second leaf in a separate run.
    guarded = leaf + normal["__fault_stack_stride"]
    cases = [
        ("below", original, size),
        ("exact", link("exact", pad_bss(leaf)), leaf),
        ("data", link("data", data), slot),
        ("code", link("code", code), size + code_padding),
        ("guard", link("guard", pad_bss(guarded)), guarded),
    ]
    for name, kernel, expected in cases:
        bounds = inspect(kernel)
        check(bounds["__kernel_end"] - base == expected, f"{name}: wrong extent")
        tables = 4 if expected <= leaf else 5
        check(bounds["STUB_TABLE_COUNT"] == tables, f"{name}: wrong stub table count")
        if name in ("code", "data"):
            section = "text" if name == "code" else "data"
            check(bounds[f"__{section}_start"] < base + leaf < bounds[f"__{section}_end"],
                  f"{section} does not cross the boundary")
        print(f"{profile}: booting {name}, {expected} bytes, {tables} stub tables", flush=True)
        if profile == "direct":
            subprocess.run([make, "--no-print-directory", "image-extent-direct",
                            f"EXTENT_ELF={kernel}", f"EXTENT_LOG={out / name}"], check=True)
        else:
            boot_efi(kernel)

    if profile == "efi":
        # The former slot would fit this image. A mismatched note alone must prevent entry.
        image = bytearray(original.read_bytes())
        note = struct.pack("<III8sIII", 7, 12, 1, b"someOS", 2, normal["HEADER_OFFSET"], slot)
        struct.pack_into("<I", image, image.index(note) + len(note) - 4, leaf)
        old = out / "old-note.elf"
        old.write_bytes(image)
        boot_efi(old, incompatible=True)
        print("efi: refused mismatched image reservation", flush=True)


if __name__ == "__main__":
    main()
