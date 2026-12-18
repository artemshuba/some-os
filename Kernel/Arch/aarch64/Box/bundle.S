// The bundle: the programs the boot runs in boxes, linked into the kernel's constants.
//
// The build makes each program its profile selects into an ELF executable in $(BUILD_DIR)/programs,
// copies it without symbols and debug information to `bundled` there, writes the selection as
// `bundled-programs.h`, and assembles this file with that directory on the include path, where
// `#include` and `.incbin` find them. Each program is a pair of labels around its bytes, and a row of
// the table below, which `Box/BundledProgram.swift` reads by program ID. The section is `.rodata.*`,
// so the kernel maps it read-only and never executable at EL1; a box gets a copy of its segments,
// never these pages.

#include "BundleTable.h"
#include "bundled-programs.h"

// One program's bytes between its two labels, and its row of the table: its ID, its address and its
// byte count, three words at the offsets of `BundleTable.h`. Each expands to one line, its statements
// apart with `;`.
#define PROGRAM_BYTES(id, name, file) arch_program_##name: ; .incbin file ; arch_program_##name##_end:
#define PROGRAM_ROW(id, name, file) \
    .quad id, arch_program_##name, arch_program_##name##_end - arch_program_##name ;

    .section .rodata.bundle, "a"

// The loader reads each program's headers a byte at a time and copies its segments into the box's
// own frames, so a program needs no alignment of its own here.
BUNDLED_PROGRAMS(PROGRAM_BYTES)

// The bundle's table: a row for each program, in the order of the list, which is the order of their
// IDs. An empty list makes an empty table, whose count is zero.
    .section .rodata.bundle_table, "a"
    .balign 8
bundle_table:
BUNDLED_PROGRAMS(PROGRAM_ROW)
bundle_table_end:

    .if ((bundle_table_end - bundle_table) % BUNDLE_ROW_SIZE) != 0
    .error "the bundle's table is not a whole number of rows"
    .endif

// arch_bundle_program_count: returns how many rows the table has.
//
// Exception level: EL1.
// Reads: nothing. Returns: x0, the count. Clobbers: x0.
// Stack: none.
    .section .text.arch_bundle_program_count, "ax"
    .global arch_bundle_program_count
    .type   arch_bundle_program_count, %function
arch_bundle_program_count:
    mov     x0, #((bundle_table_end - bundle_table) / BUNDLE_ROW_SIZE)
    ret
    .size   arch_bundle_program_count, . - arch_bundle_program_count

// Leaves in x1 the address of row x0 of the table. Clobbers x1, x2.
.macro bundle_row_address
    adrp    x1, bundle_table
    add     x1, x1, :lo12:bundle_table
    mov     x2, #BUNDLE_ROW_SIZE
    madd    x1, x0, x2, x1
.endm

// arch_bundle_program_id: returns the ID of the program in a row.
//
// Exception level: EL1.
// Reads: x0, the row, below arch_bundle_program_count. Returns: x0, the ID.
// Clobbers: x0, x1, x2.
// Stack: none.
    .section .text.arch_bundle_program_id, "ax"
    .global arch_bundle_program_id
    .type   arch_bundle_program_id, %function
arch_bundle_program_id:
    bundle_row_address
    ldr     x0, [x1, #BUNDLE_ROW_ID]
    ret
    .size   arch_bundle_program_id, . - arch_bundle_program_id

// arch_bundle_program_start: returns the address of the program in a row.
//
// Exception level: EL1.
// Reads: x0, the row, below arch_bundle_program_count. Returns: x0, the address.
// Clobbers: x0, x1, x2.
// Stack: none.
    .section .text.arch_bundle_program_start, "ax"
    .global arch_bundle_program_start
    .type   arch_bundle_program_start, %function
arch_bundle_program_start:
    bundle_row_address
    ldr     x0, [x1, #BUNDLE_ROW_ADDRESS]
    ret
    .size   arch_bundle_program_start, . - arch_bundle_program_start

// arch_bundle_program_size: returns the byte count of the program in a row.
//
// Exception level: EL1.
// Reads: x0, the row, below arch_bundle_program_count. Returns: x0, the byte count.
// Clobbers: x0, x1, x2.
// Stack: none.
    .section .text.arch_bundle_program_size, "ax"
    .global arch_bundle_program_size
    .type   arch_bundle_program_size, %function
arch_bundle_program_size:
    bundle_row_address
    ldr     x0, [x1, #BUNDLE_ROW_BYTE_COUNT]
    ret
    .size   arch_bundle_program_size, . - arch_bundle_program_size
