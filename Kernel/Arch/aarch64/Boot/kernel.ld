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
 * The kernel maps itself at the addresses it is linked at, so every load address equals its
 * virtual address and nothing is relocated. The symbols this script exports are read by `boot.S`
 * (the stack, the zeroed data, the boot tables and the bounds it maps), by `Exceptions/Vectors.S`
 * (the fault stack) and by `cpu.S`, which stores them as data for `MemoryMap.swift`; no other file
 * reads them.
 */

INCLUDE memory-map.ld

/*
 * The 4 KiB translation granule of the kernel's tables. Code, read-only data, data and each stack
 * start and end on a page, because a page is the smallest stretch with its own permissions.
 */
PAGE_SIZE = 0x1000;

/*
 * The loader reserves the image slot independently of the tree. Each level 3 table covers
 * one 2 MiB span (Arm DDI 0487 M.d, D8.2, Table D8-16). Count only occupied spans.
 */
IMAGE_SLOT_SIZE = 0x400000;
LEAF_SPAN = 0x200000;
STUB_TABLE_COUNT = 3 + ((__kernel_end - KERNEL_BASE + LEAF_SPAN - 1) / LEAF_SPAN);

/* The stretch one level 2 table covers: 1 GiB, one level 1 entry (Table D8-16). */
LEVEL2_TABLE_SPAN = 0x40000000;

/*
 * The number of table pages `boot.S` and the early mappings may use before there is a frame
 * allocator: up to 5 for the image's walk, 2 for the early console, 1 for the interrupt controller's
 * 2 MiB, and room for RAM whose ends are not on block boundaries. EFI's fragmented map
 * needed 13 in total at 256 MiB and 14 with a sentinel splitting another block.
 * Leave two spare in that profile and keep reporting table exhaustion on more fragmented maps.
 */
BOOT_TABLE_COUNT = DEFINED(arch_efi_contract) ? 17 : 13;

/*
 * The unmapped page below each stack. An overflow reaches it before it reaches the memory below,
 * and the access faults with the guard's address instead of corrupting that memory.
 */
GUARD_SIZE = PAGE_SIZE;

/*
 * The stack pointer's alignment at every public interface: SP mod 16 = 0 (Arm AAPCS64,
 * release 2026Q3, "Stack constraints at a public interface"). The bounds of the zeroed data use
 * it too, so `boot.S` can clear it in whole 8-byte words.
 */
STACK_ALIGNMENT = 16;

/*
 * The control block at the start of every thread's thread-local block, which TPIDR_EL1 points at:
 * 16 bytes, after which the variables start when their alignment is at most 16 (AArch64 TLS
 * variant 1; the offset lld gives a local-exec variable is its offset in `.tbss` plus 16).
 */
THREAD_CONTROL_BLOCK_SIZE = 16;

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
 * The most cores the kernel takes: eight, the most a GICv2 serves (Arm IHI 0048B.b, 2.1). Each
 * has a fault stack of its own. `MAX_CORES` in `include/CPUState.h` and `CoreIndex.limit` in
 * `Kernel/Support/Cores/CoreIndex.swift` repeat it; `make lint` checks that the three agree.
 */
MAX_CORES = 8;

/*
 * The distance from one core's fault stack to the next: its guard page and the stack above it.
 * Exported, with the stack's size, for `Exceptions/Vectors.S` and `boot.S`, which read them as
 * absolute symbols.
 */
__fault_stack_stride = GUARD_SIZE + FAULT_STACK_SIZE;
__fault_stack_size = FAULT_STACK_SIZE;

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

/*
 * What `boot.S` relies on to map the device tree's window as one 2 MiB block next to the image's
 * level 3 tables, under the same level 2 table.
 */
ASSERT(DEVICE_TREE_BASE % LEAF_SPAN == 0, "the device tree's window must start on a 2 MiB boundary")
ASSERT(DEVICE_TREE_RESERVE == LEAF_SPAN, "the device tree's window must be exactly 2 MiB")
ASSERT(KERNEL_BASE % LEAF_SPAN == 0, "the image must start on a 2 MiB boundary")
ASSERT(DEVICE_TREE_BASE / LEVEL2_TABLE_SPAN == KERNEL_BASE / LEVEL2_TABLE_SPAN, "the window and the image must share a 1 GiB")
ASSERT(IMAGE_SLOT_SIZE > 0 && IMAGE_SLOT_SIZE % PAGE_SIZE == 0, "invalid image reservation")
ASSERT(IMAGE_SLOT_SIZE <= LEVEL2_TABLE_SPAN - (KERNEL_BASE % LEVEL2_TABLE_SPAN), "image exceeds level 2 table")
ASSERT(__kernel_end > KERNEL_BASE && __kernel_end - KERNEL_BASE <= IMAGE_SLOT_SIZE, "image exceeds reservation")
ASSERT(STUB_TABLE_COUNT + 2 <= BOOT_TABLE_COUNT, "insufficient boot tables for image and early console")

/* Every bound `boot.S` maps is on a page, so no page holds two kinds of memory. */
ASSERT(__text_start % PAGE_SIZE == 0 && __text_end % PAGE_SIZE == 0, "code must start and end on a page")
ASSERT(__rodata_start % PAGE_SIZE == 0 && __rodata_end % PAGE_SIZE == 0, "constants must start and end on a page")
ASSERT(__data_start % PAGE_SIZE == 0 && __data_end % PAGE_SIZE == 0, "data must start and end on a page")
ASSERT(__boot_tables_start % PAGE_SIZE == 0, "the boot tables must start on a page")
ASSERT(__stack_bottom % PAGE_SIZE == 0 && __stack_top % PAGE_SIZE == 0, "the boot stack must start and end on a page")
ASSERT(__fault_stacks_start % PAGE_SIZE == 0 && __fault_stack_stride % PAGE_SIZE == 0,
       "every fault stack and its guard must start and end on a page")

/* A thread's block: its control block, then the variables, rounded to keep the stack below aligned. */
THREAD_BLOCK_SIZE = THREAD_CONTROL_BLOCK_SIZE + ALIGN(SIZEOF(.tbss), STACK_ALIGNMENT);
__thread_block_size = THREAD_BLOCK_SIZE;
ASSERT(SIZEOF(.tdata) == 0, "thread-local variables must start zero: a thread's block is zeroed, never copied")
ASSERT(ALIGNOF(.tbss) <= THREAD_CONTROL_BLOCK_SIZE, "thread-local variables must follow the control block directly")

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
        __text_start = .;
        KEEP(*(.text.boot))
        KEEP(*(.text.compiler_runtime))
        *(.text .text.*)
        . = ALIGN(PAGE_SIZE);
        __text_end = .;
    }

    /*
     * Read-only data. The Swift object's allocated `.swift_modhash` must be placed here: left
     * unplaced, the linker can put it before `.text` and move the entry point.
     */
    __rodata_start = .;
    /* Only the EFI profile has this input. LLD also emits a PT_NOTE for the loader. */
    .note.someOS : { KEEP(*(.note.someOS)) }
    .rodata : {
        *(.rodata .rodata.*)
        *(.swift_modhash)
        . = ALIGN(PAGE_SIZE);
        __rodata_end = .;
    }

    /*
     * Initialized writable data. Everything from here to `__data_end` (data, the global offset
     * table, the zeroed data and the boot tables) is mapped read-write and never executable.
     */
    .data : ALIGN(PAGE_SIZE) {
        __data_start = .;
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
     * The template of every thread's thread-local variables: the concurrency runtime's per-thread
     * words and the kernel's own (`Threads/abandon.S`). It takes no address space; nothing reads
     * it at its link address. Each thread has a block of THREAD_BLOCK_SIZE bytes, its control
     * block and then the variables, zeroed when the thread is made: at the top of its stack
     * (`Threads/context.S`), or for the boot thread `__boot_thread_block` below, which `boot.S`
     * puts in TPIDR_EL1. The variables all start zero, so `.tdata`, which would need copying into
     * each block, must stay empty; the assertions after this block check it.
     */
    .tdata : {
        *(.tdata .tdata.*)
    }

    .tbss : {
        *(.tbss .tbss.*)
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
        . = ALIGN(STACK_ALIGNMENT);
        __boot_thread_block = .;
        . += THREAD_BLOCK_SIZE;
        . = ALIGN(. + ZEROED_DATA_PROBE_SIZE, STACK_ALIGNMENT) - ZEROED_DATA_PROBE_SIZE;
        KEEP(*(.bss_last_probe))
        __bss_end = .;
    }

    /*
     * The pool of table pages for the boot translation tables. Takes no file space; `boot.S`
     * zeroes it with `.bss`, so every entry starts invalid, fills the image's table pages, and
     * publishes how many it used. `BootTablePool.swift` hands out the rest.
     */
    .boot_tables (NOLOAD) : ALIGN(PAGE_SIZE) {
        __boot_tables_start = .;
        . += BOOT_TABLE_COUNT * PAGE_SIZE;
        __boot_tables_end = .;
        __data_end = .;
    }

    /*
     * The boot stack. Takes no file space and grows down from `__stack_top`, which `boot.S`
     * loads into SP. Both bounds are exported to `cpu.S` as `arch_boot_stack_bottom` and
     * `arch_boot_stack_top`. The section's first page, below `__stack_bottom`, is never mapped:
     * the guard an overflow faults on.
     */
    .stack (NOLOAD) : ALIGN(PAGE_SIZE) {
        . += GUARD_SIZE;
        __stack_bottom = .;
        . += BOOT_STACK_SIZE;
        __stack_top = .;
    }

    /*
     * The fault stacks, one for each core, numbered from zero. Take no file space. Each is a guard
     * page that is never mapped, then the stack above it, which grows down from its top: core n's
     * top is `__fault_stacks_start + (n + 1) * __fault_stack_stride`, which
     * `Exceptions/Vectors.S` loads into SP before it reports a fault on that core. `cpu.S` exports
     * the bounds for the start-state audit.
     */
    .fault_stacks (NOLOAD) : ALIGN(PAGE_SIZE) {
        __fault_stacks_start = .;
        . += MAX_CORES * __fault_stack_stride;
        __fault_stacks_end = .;
    }

    /* One byte past the image. Exported to `cpu.S` as `arch_kernel_image_end`. */
    __kernel_end = .;

    /* Metadata nothing at run time reads: no unwinder, no other notes, no compiler banners. */
    /DISCARD/ : {
        *(.comment)
        *(.note .note.*)
        *(.eh_frame .eh_frame_hdr)
    }
}
