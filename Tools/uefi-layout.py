"""Project the shared linker layout into the Swift loader. Input is llvm-nm on the fixture."""
import sys

symbols = {}
for line in sys.stdin:
    parts = line.split()
    if len(parts) == 3 and parts[1] == "A":
        symbols[parts[2]] = int(parts[0], 16)

print("""/// Compiled from the board's linker symbols.
extension BootLayout {{
    /// Physical ranges shared with the ELF entry.
    static var board: BootLayout {{
        BootLayout(tree: 0x{DEVICE_TREE_BASE:x}, entry: 0x{KERNEL_BASE:x},
                   slotBytes: 0x{IMAGE_SLOT_SIZE:x}, headerOffset: 0x{HEADER_OFFSET:x})
    }}
}}""".format(**symbols))
