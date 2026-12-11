/*
 * The kernel's memory map: where QEMU loads each part of the image and where the boot stack lies.
 *
 * This script and `Machine/MemoryMap.swift` are the only owners of the memory map. The MMU is off
 * while the kernel runs from this map, so every load address equals its virtual address and
 * nothing is relocated. The symbols this script exports are read by `boot.S` (the stack and the
 * zeroed data) and by `cpu.S`, which stores the image and stack bounds as data for
 * `MemoryMap.swift`; no other file reads them.
 */

/*
 * RAM starts here on QEMU's `virt` machine. QEMU documents it as fixed across versions
 * (QEMU 11.1.4 docs/system/arm/virt.rst, "Hardware configuration information for bare-metal
 * programming"), and the installed QEMU's device tree agrees (node `memory@40000000`).
 */
RAM_BASE = 0x40000000;

/*
 * The largest device tree blob QEMU writes at RAM_BASE for a bare-metal ELF: 1 MiB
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

/* The kernel's first byte, and the ELF entry point `_start`. */
KERNEL_BASE = RAM_BASE + DEVICE_TREE_RESERVE;

/*
 * The 4 KiB translation granule the kernel's page tables will use. Code, read-only data and data
 * each start on a page so they can get different permissions without relinking.
 */
PAGE_SIZE = 0x1000;

/*
 * The stack pointer's alignment at every public interface: SP mod 16 = 0 (Arm AAPCS64,
 * release 2026Q3, "Stack constraints at a public interface"). The bounds of the zeroed data use
 * it too, so `boot.S` can clear it in whole 8-byte words.
 */
STACK_ALIGNMENT = 16;

/* The boot stack's size: 64 KiB, the only stack until the kernel has threads. */
BOOT_STACK_SIZE = 0x10000;

ASSERT(KERNEL_BASE - RAM_BASE >= DEVICE_TREE_MAX_SIZE,
       "the kernel must start at least 1 MiB above RAM_BASE, or QEMU leaves out the device tree")

/*
 * The entry point must be the image's first byte, at KERNEL_BASE: QEMU jumps to the ELF entry, and
 * an allocated input section placed before `.text.boot` would move `_start` without any error.
 */
ASSERT(_start == KERNEL_BASE, "_start must be the first byte of the image, at KERNEL_BASE")

ENTRY(_start)

SECTIONS
{
    . = KERNEL_BASE;

    /* The image's first byte. Exported to `cpu.S` as `arch_kernel_image_start`. */
    __kernel_start = .;

    /*
     * Code. `boot.S`'s `.text.boot` comes first, so the entry point is the image's first byte.
     * The routines the compiler may call on its own (memset, memcpy, memmove, from
     * `CompilerRuntime.S`) are kept whole whether or not today's code calls them; their rule must
     * precede the general one, which would otherwise claim them for garbage collection.
     */
    .text : ALIGN(PAGE_SIZE) {
        KEEP(*(.text.boot))
        KEEP(*(.text.compiler_runtime))
        *(.text .text.*)
    }

    /*
     * Read-only data. The Swift object's allocated `.swift_modhash` must be placed here: left
     * unplaced, the linker puts it before `.text` and moves the entry point.
     */
    .rodata : ALIGN(PAGE_SIZE) {
        *(.rodata .rodata.*)
        *(.swift_modhash)
    }

    /* Initialized writable data. */
    .data : ALIGN(PAGE_SIZE) {
        *(.data .data.*)
    }

    /*
     * The global offset table: one 64-bit address per global that compiled code reaches
     * indirectly. Swift reads the C globals of `ArchAssembly.h` through it. The linker fills it in
     * when it links the image, and nothing writes it at run time, but the linker marks it writable
     * (it is the table a dynamic loader would patch), so it sits with the writable data and keeps
     * `.rodata` read-only.
     */
    .got : {
        *(.got .got.plt)
    }

    /*
     * Zeroed data. Takes no file space; `boot.S` clears it from `__bss_start` up to `__bss_end`,
     * both 16-byte aligned.
     */
    .bss (NOLOAD) : ALIGN(STACK_ALIGNMENT) {
        __bss_start = .;
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(STACK_ALIGNMENT);
        __bss_end = .;
    }

    /*
     * The boot stack. Takes no file space and grows down from `__stack_top`, which `boot.S`
     * loads into SP. Both bounds are exported to `cpu.S` as `arch_boot_stack_bottom` and
     * `arch_boot_stack_top`. Nothing guards its bottom: an overflow writes into `.bss`.
     */
    .stack (NOLOAD) : ALIGN(STACK_ALIGNMENT) {
        __stack_bottom = .;
        . += BOOT_STACK_SIZE;
        __stack_top = .;
    }

    /* One byte past the image. Exported to `cpu.S` as `arch_kernel_image_end`. */
    __kernel_end = .;

    /* Metadata nothing at run time reads: no unwinder, no notes, no compiler banners. */
    /DISCARD/ : {
        *(.comment)
        *(.note .note.*)
        *(.eh_frame .eh_frame_hdr)
    }
}
