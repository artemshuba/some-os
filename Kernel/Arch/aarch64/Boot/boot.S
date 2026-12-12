// The kernel's entry point: the first instruction the CPU runs after the platform's loader starts
// the image.
//
// `_start` establishes what Swift code assumes already holds (interrupts masked, floating point
// usable, a stack, zeroed globals, exception vectors) and calls `kernelMain` in `Core` as early as
// it can. Its code is the same on every AArch64 board. What it relies on from the loader (AArch64
// state at EL1, the MMU off, the PC at the ELF entry point, the image at its link address, nothing
// in the general-purpose registers) is the platform's guarantee, listed in the doc comment of
// `Kernel/Platforms/QEMUVirt/Platform.swift`.

#include "CPUState.h"

// CPACR_EL1.FPEN, bits 21:20: 0b11 traps no floating-point or SIMD instruction at EL1 or EL0
// (Arm DDI 0487 M.d, D24.2.35). Every other CPACR_EL1 bit is left zero.
    .equ    CPACR_EL1_FPEN_SHIFT, 20
    .equ    CPACR_EL1_FPEN_NO_TRAP, 0x3
    .equ    CPACR_EL1_FP_ENABLED, CPACR_EL1_FPEN_NO_TRAP << CPACR_EL1_FPEN_SHIFT

// The SPSel immediate that makes SP name SP_ELx, the current level's own stack pointer, rather
// than SP_EL0: SPSel.SP, bit 0, set to 1 (Arm DDI 0487 M.d, C5.2.19).
    .equ    SPSEL_CURRENT_LEVEL, 1

// The width of one store while zeroing `.bss`. The linker script aligns both of its bounds to
// 16 bytes, so whole 8-byte words cover it exactly and no store is unaligned.
    .equ    BSS_STORE_BYTES, 8

    .section .text.boot, "ax"
    .global _start
    .type   _start, %function

// _start: the ELF entry point.
//
// Exception level: EL1, as the platform's loader starts the image. Checked later, in Swift, by
//   `Machine.verifyStartState`.
// Reads: no register; the linker symbols __stack_top, __bss_start and __bss_end, and the vector
//   table's address, arch_vectors.
// Clobbers: x0, x1, x29, x30, SP, DAIF, CPACR_EL1, SPSel, VBAR_EL1.
// Stack: none on entry; installs the boot stack in step 3.
// Never returns.
_start:
    // Step 1: mask every interrupt class. The CPU resets with them masked; a loader might not
    // leave them so, and nothing can take an interrupt until the vector table exists.
    msr     daifset, #DAIF_ALL_MASKED

    // Step 2: stop floating-point and SIMD instructions from trapping. CPACR_EL1.FPEN resets to an
    // UNKNOWN value (Arm DDI 0487 M.d, D24.2.35), and QEMU resets it to zero, which traps them
    // (QEMU 11.1.4 target/arm/helper.c, cpacr_reset writes 0). Compiled Swift uses SIMD registers
    // in ordinary code (a `ldr q0` within the first few instructions of `kernelMain`). The ISB
    // makes the new value apply to the next instruction.
    mov     x0, #CPACR_EL1_FP_ENABLED
    msr     cpacr_el1, x0
    isb

    // Step 3: install the boot stack. SP becomes SP_EL1, pointing at the stack's top; the
    // stack grows down from there.
    msr     spsel, #SPSEL_CURRENT_LEVEL
    adrp    x0, __stack_top
    add     x0, x0, :lo12:__stack_top
    mov     sp, x0

    // Step 4: zero `.bss`. Swift's globals start out zero only if this runs; the loader is not
    // relied on to have cleared memory that takes no file space.
    adrp    x0, __bss_start
    add     x0, x0, :lo12:__bss_start
    adrp    x1, __bss_end
    add     x1, x1, :lo12:__bss_end
1:  cmp     x0, x1
    b.hs    2f
    str     xzr, [x0], #BSS_STORE_BYTES
    b       1b

    // Step 5: install the exception vectors, so a fault or a Swift trap from here on is reported.
    // Not earlier: the fault path keeps its flag in `.bss`, which step 4 has just cleared. VBAR_EL1
    // holds the table's base for every exception taken to EL1 (Arm DDI 0487 M.d, D24.2.213); the
    // ISB makes the new value apply to the next instruction.
2:  adrp    x0, arch_vectors
    add     x0, x0, :lo12:arch_vectors
    msr     vbar_el1, x0
    isb

    // Step 6: enter Swift. A zero frame pointer and link register end a debugger's backtrace
    // here (Arm AAPCS64, release 2026Q3, "The Frame Pointer": address zero ends the frame chain).
    // `kernelMain` never returns; if it did, the CPU stops for good.
    mov     x29, xzr
    mov     x30, xzr
    bl      kernelMain
    b       arch_halt

    .size   _start, . - _start
