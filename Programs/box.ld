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
    }

    . = ALIGN(BOX_PAGE_SIZE);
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
