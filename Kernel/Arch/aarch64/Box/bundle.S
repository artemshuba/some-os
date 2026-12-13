// The bundle: the programs the boot runs in boxes, linked into the kernel's constants.
//
// The Makefile builds each program from `Programs/` and `Programs/standard/` into an ELF executable
// in $(BUILD_DIR)/programs and assembles this file with that directory on the include path, where
// `.incbin` finds them. Each program is a pair of labels around its bytes, and a row of the table
// below, which `Box/BundledProgram.swift` reads. The section is `.rodata.*`, so the kernel maps it
// read-only and never executable at EL1; a box gets a copy of its segments, never these pages.

    .section .rodata.bundle, "a"

// The loader reads each program's headers a byte at a time and copies its segments into the box's
// own frames, so a program needs no alignment of its own here.
arch_program_first:
    .incbin "first.elf"
arch_program_first_end:
arch_program_intruder:
    .incbin "intruder.elf"
arch_program_intruder_end:
arch_program_hijacker:
    .incbin "hijacker.elf"
arch_program_hijacker_end:
arch_program_stackrunner:
    .incbin "stackrunner.elf"
arch_program_stackrunner_end:
arch_program_undefined:
    .incbin "undefined.elf"
arch_program_undefined_end:
arch_program_sandbox:
    .incbin "sandbox.elf"
arch_program_sandbox_end:
arch_program_spinner:
    .incbin "spinner.elf"
arch_program_spinner_end:
arch_program_twin:
    .incbin "twin.elf"
arch_program_twin_end:
arch_program_hello:
    .incbin "hello.elf"
arch_program_hello_end:
arch_program_grower:
    .incbin "grower.elf"
arch_program_grower_end:
arch_program_writablecode:
    .incbin "writablecode.elf"
arch_program_writablecode_end:
arch_program_recycler:
    .incbin "recycler.elf"
arch_program_recycler_end:
arch_program_primes:
    .incbin "primes.elf"
arch_program_primes_end:

// The bundle's table: for each program, its address and its byte count, two words, in the order
// of `BundledProgram`'s cases.
    .equ    ROW_SHIFT, 4
    .section .rodata.bundle_table, "a"
    .balign 8
bundle_table:
    .quad   arch_program_first, arch_program_first_end - arch_program_first
    .quad   arch_program_intruder, arch_program_intruder_end - arch_program_intruder
    .quad   arch_program_hijacker, arch_program_hijacker_end - arch_program_hijacker
    .quad   arch_program_stackrunner, arch_program_stackrunner_end - arch_program_stackrunner
    .quad   arch_program_undefined, arch_program_undefined_end - arch_program_undefined
    .quad   arch_program_sandbox, arch_program_sandbox_end - arch_program_sandbox
    .quad   arch_program_spinner, arch_program_spinner_end - arch_program_spinner
    .quad   arch_program_twin, arch_program_twin_end - arch_program_twin
    .quad   arch_program_hello, arch_program_hello_end - arch_program_hello
    .quad   arch_program_grower, arch_program_grower_end - arch_program_grower
    .quad   arch_program_writablecode, arch_program_writablecode_end - arch_program_writablecode
    .quad   arch_program_recycler, arch_program_recycler_end - arch_program_recycler
    .quad   arch_program_primes, arch_program_primes_end - arch_program_primes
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
