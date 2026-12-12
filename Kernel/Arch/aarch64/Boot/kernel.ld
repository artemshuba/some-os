/*
 * The kernel's image layout: how its sections are ordered, aligned and exported, and where its
 * stacks lie. Nothing here depends on the board.
 *
 * Where the image starts is the board's fact and comes from the platform's `memory-map.ld`, which
 * defines RAM_BASE, DEVICE_TREE_BASE, DEVICE_TREE_MAX_SIZE, DEVICE_TREE_RESERVE and KERNEL_BASE.
 * The Makefile puts `Kernel/Platforms/<board>` on the linker's search path, so the INCLUDE below
 * finds the board's copy. These two scripts and `Machine/MemoryMap.swift` are the only owners of
 * the memory map.
 *
 * The MMU is off while the kernel runs from this map, so every load address equals its virtual
 * address and nothing is relocated. The symbols this script exports are read by `boot.S` (the
 * stack and the zeroed data), by `Exceptions/Vectors.S` (the fault stack) and by `cpu.S`, which
 * stores the device tree's window and the image and stack bounds as data for `MemoryMap.swift`;
 * no other file reads them.
 */

INCLUDE memory-map.ld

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

/* The size of each of the two probe words of the zeroed data in `cpu.S`: 8 bytes. */
ZEROED_DATA_PROBE_SIZE = 8;

/* The boot stack's size: 64 KiB, the only stack until the kernel has threads. */
BOOT_STACK_SIZE = 0x10000;

/*
 * The fault stack's size: 8 KiB. A fault the kernel does not return from is reported on it, so the
 * report does not depend on the stack that may have caused the fault. `panic` and the console's
 * driver need far less.
 */
FAULT_STACK_SIZE = 0x2000;

/*
 * The entry point must be the image's first byte, at KERNEL_BASE: QEMU jumps to the ELF entry, and
 * an allocated input section placed before `.text.boot` would move `_start` without any error.
 */
ASSERT(_start == KERNEL_BASE, "_start must be the first byte of the image, at KERNEL_BASE")

/*
 * The device tree's window lies wholly below the image, so the kernel's own bytes never overwrite
 * the blob and a read of the window never reads the kernel.
 */
ASSERT(__device_tree_end <= __kernel_start, "the device tree's window must end at or below the image")

/* The probe words of the zeroed data are its first and last words (see `.bss` below). */
ASSERT(arch_zeroed_data_first_probe == __bss_start, "the first probe word must start .bss")
ASSERT(arch_zeroed_data_last_probe + ZEROED_DATA_PROBE_SIZE == __bss_end, "the last probe word must end .bss")

ENTRY(_start)

SECTIONS
{
    /*
     * The memory the platform's loader leaves the device tree blob in: the whole reserve below
     * the kernel, of which the blob's header says how much it fills. Not part of the image and
     * not loaded from the file. Exported to `cpu.S` as `arch_device_tree_start` and
     * `arch_device_tree_end`, which `MemoryMap.swift` reads.
     */
    __device_tree_start = DEVICE_TREE_BASE;
    __device_tree_end = DEVICE_TREE_BASE + DEVICE_TREE_RESERVE;

    . = KERNEL_BASE;

    /* The image's first byte. Exported to `cpu.S` as `arch_kernel_image_start`. */
    __kernel_start = .;

    /*
     * Code. `boot.S`'s `.text.boot` comes first, so the entry point is the image's first byte.
     * The exception vector table, `.text.vectors`, falls under the general rule: its section is
     * aligned to 0x800 bytes by `Vectors.S` itself, and `boot.S` refers to it, so it is kept.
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
     * unplaced, the linker can put it before `.text` and move the entry point.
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
     * both 16-byte aligned. The two probe words of `cpu.S`, `arch_zeroed_data_first_probe` and
     * `arch_zeroed_data_last_probe`, are its first and last words: their sections have names the
     * `.bss.*` pattern does not match, so they are placed exactly here and nowhere in the middle.
     * The last one is placed so that it ends on a 16-byte boundary, which is `__bss_end`.
     * `Machine.verifyStartState` requires both to read zero, which proves the loop covered the
     * whole range. The assertions after this block check the placement.
     */
    .bss (NOLOAD) : ALIGN(STACK_ALIGNMENT) {
        __bss_start = .;
        KEEP(*(.bss_first_probe))
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(. + ZEROED_DATA_PROBE_SIZE, STACK_ALIGNMENT) - ZEROED_DATA_PROBE_SIZE;
        KEEP(*(.bss_last_probe))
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

    /*
     * The fault stack. Takes no file space and grows down from `__fault_stack_top`, which
     * `Exceptions/Vectors.S` loads into SP before it reports a fault. No code reads
     * `__fault_stack_bottom`; it is exported so the stack's size can be read from the linked image
     * with `llvm-nm`.
     */
    .fault_stack (NOLOAD) : ALIGN(STACK_ALIGNMENT) {
        __fault_stack_bottom = .;
        . += FAULT_STACK_SIZE;
        __fault_stack_top = .;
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
