// The bundle: the programs the boot runs in boxes, linked into the kernel's constants.
//
// The Makefile builds each program in its list, BUNDLED_PROGRAMS, into an ELF executable in
// $(BUILD_DIR)/programs, copies it without symbols and debug information to `bundled` there, writes
// the list as `bundled-programs.h`, and assembles this file with that directory on the include path,
// where `#include` and `.incbin` find them. Each program is a pair of labels around its bytes, and a
// row of the table below, which `Box/BundledProgram.swift` reads. The section is `.rodata.*`, so the
// kernel maps it read-only and never executable at EL1; a box gets a copy of its segments, never
// these pages.

#include "bundled-programs.h"

// One program's bytes between its two labels, and its row of the table: its address and its byte
// count, two words. Each expands to one line, its statements apart with `;`.
#define PROGRAM_BYTES(name, file) arch_program_##name: ; .incbin file ; arch_program_##name##_end:
#define PROGRAM_ROW(name, file) .quad arch_program_##name, arch_program_##name##_end - arch_program_##name ;

    .section .rodata.bundle, "a"

// The loader reads each program's headers a byte at a time and copies its segments into the box's
// own frames, so a program needs no alignment of its own here.
BUNDLED_PROGRAMS(PROGRAM_BYTES)

// The bundle's table: for each program, its address and its byte count, two words, in the order
// of the list, which is the order of `BundledProgram`'s cases.
    .equ    ROW_SHIFT, 4
    .section .rodata.bundle_table, "a"
    .balign 8
bundle_table:
BUNDLED_PROGRAMS(PROGRAM_ROW)
bundle_table_end:

// arch_bundle_program_count: returns how many programs the table holds.
//
// Exception level: EL1.
// Reads: nothing. Returns: x0, the count. Clobbers: x0.
// Stack: none.
    .section .text.arch_bundle_program_count, "ax"
    .global arch_bundle_program_count
    .type   arch_bundle_program_count, %function
arch_bundle_program_count:
    mov     x0, #((bundle_table_end - bundle_table) >> ROW_SHIFT)
    ret
    .size   arch_bundle_program_count, . - arch_bundle_program_count

// arch_bundle_program_start: returns the address of a program.
//
// Exception level: EL1.
// Reads: x0, the program's index, below arch_bundle_program_count. Returns: x0, the address.
// Clobbers: x0, x1.
// Stack: none.
    .section .text.arch_bundle_program_start, "ax"
    .global arch_bundle_program_start
    .type   arch_bundle_program_start, %function
arch_bundle_program_start:
    adrp    x1, bundle_table
    add     x1, x1, :lo12:bundle_table
    add     x1, x1, x0, lsl #ROW_SHIFT
    ldr     x0, [x1]
    ret
    .size   arch_bundle_program_start, . - arch_bundle_program_start

// arch_bundle_program_size: returns the byte count of a program.
//
// Exception level: EL1.
// Reads: x0, the program's index, below arch_bundle_program_count. Returns: x0, the byte count.
// Clobbers: x0, x1.
// Stack: none.
    .section .text.arch_bundle_program_size, "ax"
    .global arch_bundle_program_size
    .type   arch_bundle_program_size, %function
arch_bundle_program_size:
    adrp    x1, bundle_table
    add     x1, x1, :lo12:bundle_table
    add     x1, x1, x0, lsl #ROW_SHIFT
    ldr     x0, [x1, #8]
    ret
    .size   arch_bundle_program_size, . - arch_bundle_program_size
