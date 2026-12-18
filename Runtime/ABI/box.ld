/*
 * The layout of a program that runs in a box: an ELF executable linked at the start of the box's
 * region, BoxLayout.programBase in Kernel/Support/Box/BoxLayout.swift, entry first.
 *
 * Each kind of section gets pages of its own, so the linker makes one loadable segment per kind,
 * with the permissions of its sections: code (read, execute), constants (read), data and zeroes
 * (read, write). The loader (ELFImage) maps each segment's pages for that use, and refuses a
 * segment that is both writable and executable. The ELF headers lie outside every segment: the box
 * never sees them.
 */

ENTRY(_start)

/* The start of a box's region: 512 GiB, entry 1 of the box's level 0 table. */
BOX_PROGRAM_BASE = 0x8000000000;

/* The page, which every segment starts on. */
BOX_PAGE_SIZE = 4096;

SECTIONS
{
    . = BOX_PROGRAM_BASE;

    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
    }

    . = ALIGN(BOX_PAGE_SIZE);
    .rodata : {
        *(.rodata .rodata.*)
        /* A Swift object's allocated section. Left unplaced, it gets a page of its own, or a place
         * that depends on which sections follow. */
        *(.swift_modhash)
    }

    /*
     * The lists of constructors and destructors, which the C library's start and exit run, under
     * the names picolibc reads (its own picolibc.ld.in); and the table of addresses its code reads
     * weak symbols through, which the linker fills. The linker counts both as writable, so they
     * open the data pages, and the program is linked with -z norelro so that they share one
     * segment with the data rather than a segment of their own off a page.
     */
    . = ALIGN(BOX_PAGE_SIZE);
    .init_array : {
        PROVIDE_HIDDEN(__preinit_array_start = .);
        PROVIDE_HIDDEN(__bothinit_array_start = .);
        KEEP(*(.preinit_array))
        PROVIDE_HIDDEN(__preinit_array_end = .);
        PROVIDE_HIDDEN(__init_array_start = .);
        KEEP(*(SORT_BY_INIT_PRIORITY(.init_array.*)))
        KEEP(*(.init_array))
        PROVIDE_HIDDEN(__init_array_end = .);
        PROVIDE_HIDDEN(__bothinit_array_end = .);
        PROVIDE_HIDDEN(__fini_array_start = .);
        KEEP(*(SORT_BY_INIT_PRIORITY(.fini_array.*)))
        KEEP(*(.fini_array))
        /* picolibc's entry that runs the atexit handlers, in .fini_array_onexit, last in the list
         * and so run first. */
        KEEP(*(.fini_array*))
        PROVIDE_HIDDEN(__fini_array_end = .);
    }

    .got : {
        *(.got .got.*)
    }

    .data : {
        *(.data .data.*)
    }

    .bss : {
        *(.bss .bss.* COMMON)
    }

    /DISCARD/ : {
        *(.comment .note.* .eh_frame .eh_frame_hdr)
    }
}
