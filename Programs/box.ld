/*
 * The layout of a program that runs in a box: everything from the start of the box's region,
 * BoxLayout.programBase in Kernel/Support/Box/BoxLayout.swift, entry first.
 *
 * Stage 1 of M4 loads a program as flat bytes, one stretch of code and constants, so this script
 * puts `_start` at the first byte and keeps no writable data. The ELF loader of stage 3 replaces
 * this with segments.
 */

ENTRY(_start)

/* The start of a box's region: 512 GiB, entry 1 of the box's level 0 table. */
BOX_PROGRAM_BASE = 0x8000000000;

SECTIONS
{
    . = BOX_PROGRAM_BASE;

    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
        *(.rodata .rodata.*)
    }

    /DISCARD/ : {
        *(.data .data.* .bss .bss.* .comment .note.*)
    }
}
