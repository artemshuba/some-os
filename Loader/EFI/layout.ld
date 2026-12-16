/* The board and slot definitions precede these symbols in the generated linker input. */
/* Last 256 KiB below the entry contain the header page and descriptor array. */
HEADER_BASE = KERNEL_BASE - 0x40000;
HEADER_OFFSET = HEADER_BASE - DEVICE_TREE_BASE;
MAP_CAPACITY = KERNEL_BASE - HEADER_BASE - PAGE_SIZE;
SLOT_END = KERNEL_BASE + IMAGE_SLOT_SIZE;
ASSERT(PAGE_SIZE == 4096, "handoff requires EFI page size")
ASSERT(HEADER_OFFSET >= 0x101000, "no room for the firmware device tree")
ASSERT(IMAGE_SLOT_SIZE % PAGE_SIZE == 0, "unaligned kernel reservation")
