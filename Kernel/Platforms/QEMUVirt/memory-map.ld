/*
 * The board's part of the memory map: where RAM starts on QEMU's `virt` machine, where its loader
 * leaves the device tree, and so where the kernel is linked.
 *
 * `Kernel/Arch/aarch64/Boot/kernel.ld` reads this file with `INCLUDE memory-map.ld`; the Makefile
 * gives the linker this directory with `-L`. The two scripts and `Machine/MemoryMap.swift` are the
 * only owners of the memory map. Nothing here is read by Swift directly: `kernel.ld` exports the
 * symbols the kernel uses.
 */

/*
 * RAM starts here on QEMU's `virt` machine. QEMU documents it as fixed across versions
 * (QEMU 11.1.4 docs/system/arm/virt.rst, "Hardware configuration information for bare-metal
 * programming"), and the installed QEMU's device tree agrees (node `memory@40000000`).
 */
RAM_BASE = 0x40000000;

/*
 * Where QEMU writes the device tree blob for a bare-metal ELF: the start of RAM, with no pointer
 * to it in any register (observed with QEMU 11.1.4: the blob's magic number is at RAM_BASE and
 * `x0` is zero at entry).
 */
DEVICE_TREE_BASE = RAM_BASE;

/*
 * The largest device tree blob QEMU writes at DEVICE_TREE_BASE for a bare-metal ELF: 1 MiB
 * (QEMU 11.1.4 system/device_tree.c, FDT_MAX_SIZE; the installed QEMU's dumped blob is exactly
 * 1048576 bytes). QEMU silently skips the blob when the image starts less than this above
 * RAM_BASE: in QEMU 11.1.4 hw/arm/boot.c, arm_setup_direct_kernel_boot stores the image's lowest
 * address as info->dtb_limit, and arm_load_kernel passes that limit to arm_load_dtb.
 */
DEVICE_TREE_MAX_SIZE = 0x100000;

/*
 * The room left for the device tree below the kernel: 2 MiB. Twice the blob's current size, so
 * a larger blob in a later QEMU still fits, and the kernel starts on a 2 MiB block boundary that
 * the page tables can map with a single block descriptor.
 */
DEVICE_TREE_RESERVE = 0x200000;

/* EFI handoff v2 uses the final 256 KiB of this window. Direct boot uses the entire window. */
HEADER_OFFSET = DEVICE_TREE_RESERVE - 0x40000;

/* The kernel's first byte, and the ELF entry point `_start`. */
KERNEL_BASE = RAM_BASE + DEVICE_TREE_RESERVE;

ASSERT(KERNEL_BASE - DEVICE_TREE_BASE >= DEVICE_TREE_MAX_SIZE,
       "the kernel must start at least 1 MiB above the device tree, or QEMU leaves the device tree out")
