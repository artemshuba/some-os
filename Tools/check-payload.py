"""Reject ELF content lost in extraction and PE wrappers that alter its addressing."""
from pathlib import Path
import struct
import sys


def require(condition, reason):
    if not condition:
        raise SystemExit("EFI packaging error: " + reason)


def check_elf(data, payload):
    """ELF64 section headers, ELF gABI §4. Only immutable self-contained content may move."""
    start, = struct.unpack_from("<Q", data, 40)
    size, count, strings = struct.unpack_from("<HHH", data, 58)
    sections = [struct.unpack_from("<IIQQQQIIQQ", data, start + size * i) for i in range(count)]
    names = sections[strings][4]
    seen = False
    for name_at, kind, flags, address, offset, length, *_ in sections:
        name = data[names + name_at:].split(b"\0", 1)[0].decode()
        if name == ".payload":
            require(not seen and flags & 0x407 == 6 and address == 4096, "payload must be RX at 4096")
            require(payload and data[offset:offset + length] == payload, "truncated ELF payload")
            seen = True
        else:
            require(name in ("", ".dynsym", ".gnu.hash", ".hash", ".dynstr", ".dynamic",
                             ".symtab", ".shstrtab", ".strtab"), "unexpected ELF section " + name)
            require(kind not in (4, 9, 19), "payload needs relocation")
    require(seen, "no ELF payload")


def check_pe(data, payload):
    """PE/COFF optional header and data directories (PE32+), UEFI 2.11 §2.1."""
    pe, = struct.unpack_from("<I", data, 60)
    signature, machine, count = struct.unpack_from("<4sHH", data, pe)
    require(signature == b"PE\0\0" and machine == 0xaa64, "expected ARM64 PE")
    header = pe + 24
    word = lambda offset: struct.unpack_from("<H", data, header + offset)[0]
    field = lambda offset: struct.unpack_from("<I", data, header + offset)[0]
    require(word(0) == 0x20b and word(68) == 10, "expected PE32+ EFI application")
    require(field(16) == field(32) == 4096, "unexpected PE entry or alignment")
    for directory in (1, 9, 12, 13):
        require(field(112 + directory * 8) == 0, "PE imports or TLS")
    reloc = field(112 + 5 * 8)
    require(reloc and field(116 + 5 * 8) >= 12, "missing base relocation")
    text = False
    fixup = False
    for index in range(count):
        at = header + word(-4) + 40 * index
        name, length, rva, _, offset = struct.unpack_from("<8sIIII", data, at)
        flags, = struct.unpack_from("<I", data, at + 36)
        if name.rstrip(b"\0") == b".text":
            require(flags & 0xe0000000 == 0x60000000, "PE code must be RX")
            text = rva == field(16) and length == len(payload) and data[offset:offset + length] == payload
        if rva == reloc:
            page, size, item = struct.unpack_from("<IIH", data, offset)
            fixup = page >= 4096 + len(payload) and size == 12 and item >> 12 == 10
    require(text and fixup, "incorrect PE payload or pointer relocation")


elf, raw, pe = [Path(path).read_bytes() for path in sys.argv[1:]]
check_elf(elf, raw)
check_pe(pe, raw)
