// The way into a box at EL0 and the way back out.
//
// A box runs on its kernel thread, one call at a time: `arch_run_box` saves what the thread needs
// back, loads the box's registers from its frame and enters EL0 with ERET. The box runs until it
// takes an exception: a supervisor call, a fault or an interrupt. The CPU then enters EL1 through
// entry 8 or 9 of the vector table (Arm DDI 0487 M.d, D1.4.1.6, R_RYXCL) on SP_EL1, which still
// points at what `arch_run_box` saved, since nothing at EL0 can move it. `box_exit` stores the
// box's registers in the frame and returns from `arch_run_box` as an ordinary function would.
//
// So Swift never runs in exception context on the way out of a box: the handler is the caller of
// `arch_run_box`, on the box's thread, in thread context. An interrupt from EL0 is not served here
// either. It is left pending, and when `box_exit` restores the thread's interrupt mask the CPU
// takes it again at EL1, through `interrupt_entry` and `kernelInterrupt`, as any interrupt of kernel
// code. The exception paths stay the two the vector table always had.

#include "BoxFrame.h"
#include "CPUState.h"

// What `arch_run_box` saves of its caller below SP, which SP_EL1 points at while the box runs.
//
//   0    x19 ... x28, in pairs     80 bytes
//   80   x29, x30                  16 bytes
//   96   d8 ... d15, in pairs      64 bytes
//   160  the frame's address, DAIF 16 bytes
//   176  FPCR, FPSR                16 bytes
//   192  TPIDR_EL0                  8 bytes, then 8 bytes unused
//   208  the end
//
// FPCR, FPSR and TPIDR_EL0 are the registers a box sets at EL0 that the kernel has too: one
// register each for the whole CPU, which neither the exception entry nor the thread switch touches.
// The box's values go to its frame and the kernel's come back, so a box's rounding mode, flags or
// thread word never reach kernel code, nor another box.
    .equ    SAVED_X19, 0
    .equ    SAVED_X29, 80
    .equ    SAVED_D8, 96
    .equ    SAVED_FRAME, 160
    .equ    SAVED_MASKS, 168
    .equ    SAVED_FLOATING_POINT, 176
    .equ    SAVED_THREAD_WORD, 192
    .equ    SAVED_SIZE, 208

// The two registers the vector entries push below the saved area before branching to `box_exit`,
// one pair, which keeps SP 16-byte aligned.
    .equ    SCRATCH_SIZE, 16

    .if     SAVED_SIZE % 16
    .error  "the saved area must keep the stack 16-byte aligned"
    .endif

    .if     BOX_FRAME_VECTORS % 16
    .error  "the box frame's SIMD registers must start 16-byte aligned"
    .endif

// SPSR_EL1.M, bits 4:0, and DAIF, bits 9:6 (Arm DDI 0487 M.d, D24.2.164). Both are cleared in the
// PSTATE a box is entered with, whatever the frame holds: M 0b00000 is EL0 in AArch64 state, and
// DAIF clear takes the box's interrupts. As two masks, each a run of ones a BIC can encode.
    .equ    SPSR_MODE_BITS, 0x1f
    .equ    SPSR_MASK_BITS, 0x3c0

// box_general: every general-purpose register of the box frame but x0 and x1, at its offset,
// through `base`. Expanded with `stp, str` to save and `ldp, ldr` to load. x0 and x1 are handled
// apart: on the way in, `base` is x0; on the way out, they were pushed by the vector entry.
    .macro  box_general pair, single, base
    \pair   x2, x3, [\base, #(BOX_FRAME_GENERAL + 2 * 8)]
    \pair   x4, x5, [\base, #(BOX_FRAME_GENERAL + 4 * 8)]
    \pair   x6, x7, [\base, #(BOX_FRAME_GENERAL + 6 * 8)]
    \pair   x8, x9, [\base, #(BOX_FRAME_GENERAL + 8 * 8)]
    \pair   x10, x11, [\base, #(BOX_FRAME_GENERAL + 10 * 8)]
    \pair   x12, x13, [\base, #(BOX_FRAME_GENERAL + 12 * 8)]
    \pair   x14, x15, [\base, #(BOX_FRAME_GENERAL + 14 * 8)]
    \pair   x16, x17, [\base, #(BOX_FRAME_GENERAL + 16 * 8)]
    \pair   x18, x19, [\base, #(BOX_FRAME_GENERAL + 18 * 8)]
    \pair   x20, x21, [\base, #(BOX_FRAME_GENERAL + 20 * 8)]
    \pair   x22, x23, [\base, #(BOX_FRAME_GENERAL + 22 * 8)]
    \pair   x24, x25, [\base, #(BOX_FRAME_GENERAL + 24 * 8)]
    \pair   x26, x27, [\base, #(BOX_FRAME_GENERAL + 26 * 8)]
    \pair   x28, x29, [\base, #(BOX_FRAME_GENERAL + 28 * 8)]
    \single x30, [\base, #(BOX_FRAME_GENERAL + 30 * 8)]
    .endm

// box_vectors: every SIMD register of the box frame through `base`, with `stp` or `ldp`.
    .macro  box_vectors pair, base
    \pair   q0, q1, [\base, #(BOX_FRAME_VECTORS + 0 * 16)]
    \pair   q2, q3, [\base, #(BOX_FRAME_VECTORS + 2 * 16)]
    \pair   q4, q5, [\base, #(BOX_FRAME_VECTORS + 4 * 16)]
    \pair   q6, q7, [\base, #(BOX_FRAME_VECTORS + 6 * 16)]
    \pair   q8, q9, [\base, #(BOX_FRAME_VECTORS + 8 * 16)]
    \pair   q10, q11, [\base, #(BOX_FRAME_VECTORS + 10 * 16)]
    \pair   q12, q13, [\base, #(BOX_FRAME_VECTORS + 12 * 16)]
    \pair   q14, q15, [\base, #(BOX_FRAME_VECTORS + 14 * 16)]
    \pair   q16, q17, [\base, #(BOX_FRAME_VECTORS + 16 * 16)]
    \pair   q18, q19, [\base, #(BOX_FRAME_VECTORS + 18 * 16)]
    \pair   q20, q21, [\base, #(BOX_FRAME_VECTORS + 20 * 16)]
    \pair   q22, q23, [\base, #(BOX_FRAME_VECTORS + 22 * 16)]
    \pair   q24, q25, [\base, #(BOX_FRAME_VECTORS + 24 * 16)]
    \pair   q26, q27, [\base, #(BOX_FRAME_VECTORS + 26 * 16)]
    \pair   q28, q29, [\base, #(BOX_FRAME_VECTORS + 28 * 16)]
    \pair   q30, q31, [\base, #(BOX_FRAME_VECTORS + 30 * 16)]
    .endm

// kernel_saved: the caller's registers `arch_run_box` keeps, through SP, with `stp` or `ldp`.
    .macro  kernel_saved pair
    \pair   x19, x20, [sp, #(SAVED_X19 + 0)]
    \pair   x21, x22, [sp, #(SAVED_X19 + 16)]
    \pair   x23, x24, [sp, #(SAVED_X19 + 32)]
    \pair   x25, x26, [sp, #(SAVED_X19 + 48)]
    \pair   x27, x28, [sp, #(SAVED_X19 + 64)]
    \pair   x29, x30, [sp, #SAVED_X29]
    \pair   d8, d9, [sp, #(SAVED_D8 + 0)]
    \pair   d10, d11, [sp, #(SAVED_D8 + 16)]
    \pair   d12, d13, [sp, #(SAVED_D8 + 32)]
    \pair   d14, d15, [sp, #(SAVED_D8 + 48)]
    .endm

// arch_run_box: runs a box until it takes an exception.
//
// Exception level: EL1, thread context, on the box's kernel thread.
// Reads: x0, the box frame, 16-byte aligned, which the box's registers come from and go back to;
//   x1, the value for TTBR0_EL1: the box's level 0 table and, in bits 63:48, its address space
//   identifier. The kernel's mappings are entry 0 of every box's table, so the code after the
//   switch is still mapped.
// Returns: x0, BOX_STOPPED_SYNCHRONOUS or BOX_STOPPED_INTERRUPT, with the frame holding the box's
//   registers at that moment and, for a synchronous exception, ESR_EL1 and FAR_EL1. TTBR0_EL1 still
//   names the box's tables. FPCR, FPSR, TPIDR_EL0 and the interrupt mask are the caller's again.
// Clobbers: every register the C calling convention lets a call change.
// Stack: SAVED_SIZE bytes, and SCRATCH_SIZE below them while `box_exit` runs.
    .section .text.arch_run_box, "ax"
    .global arch_run_box
    .type   arch_run_box, %function
arch_run_box:
    sub     sp, sp, #SAVED_SIZE
    kernel_saved stp
    mrs     x9, daif
    stp     x0, x9, [sp, #SAVED_FRAME]
    mrs     x9, fpcr
    mrs     x10, fpsr
    stp     x9, x10, [sp, #SAVED_FLOATING_POINT]
    mrs     x9, tpidr_el0
    str     x9, [sp, #SAVED_THREAD_WORD]

    // Nothing may interrupt between loading the box's registers and ERET: the exception return
    // registers and SP_EL0 must reach EL0 as loaded.
    msr     daifset, #DAIF_ALL_MASKED

    msr     ttbr0_el1, x1
    isb

    ldr     x9, [x0, #BOX_FRAME_STACK_POINTER]
    msr     sp_el0, x9
    ldp     x9, x10, [x0, #BOX_FRAME_PROGRAM_COUNTER]
    bic     x10, x10, #SPSR_MODE_BITS
    bic     x10, x10, #SPSR_MASK_BITS
    msr     elr_el1, x9
    msr     spsr_el1, x10
    ldp     x9, x10, [x0, #BOX_FRAME_FLOATING_POINT_CONTROL]
    msr     fpcr, x9
    msr     fpsr, x10
    ldr     x9, [x0, #BOX_FRAME_THREAD_WORD]
    msr     tpidr_el0, x9
    box_vectors ldp, x0
    box_general ldp, ldr, x0
    ldp     x0, x1, [x0, #BOX_FRAME_GENERAL]
    eret
    .size   arch_run_box, . - arch_run_box

// box_exit: the way out of a box, from entry 8 or 9 of the vector table.
//
// Exception level: EL1, every interrupt class masked by the exception entry.
// Reads: x0, BOX_STOPPED_SYNCHRONOUS or BOX_STOPPED_INTERRUPT; the box's x0 and x1 at SP, which the
//   vector entry pushed; above them, what `arch_run_box` saved; every other register as the box
//   left it.
// Returns: from `arch_run_box`, to its caller, with x0 as it came.
    .section .text.box_exit, "ax"
    .global box_exit
    .type   box_exit, %function
box_exit:
    ldr     x1, [sp, #(SCRATCH_SIZE + SAVED_FRAME)]
    box_general stp, str, x1
    ldp     x2, x3, [sp], #SCRATCH_SIZE
    stp     x2, x3, [x1, #BOX_FRAME_GENERAL]

    mrs     x2, sp_el0
    str     x2, [x1, #BOX_FRAME_STACK_POINTER]
    mrs     x2, elr_el1
    mrs     x3, spsr_el1
    stp     x2, x3, [x1, #BOX_FRAME_PROGRAM_COUNTER]
    mrs     x2, fpcr
    mrs     x3, fpsr
    stp     x2, x3, [x1, #BOX_FRAME_FLOATING_POINT_CONTROL]
    mrs     x2, esr_el1
    mrs     x3, far_el1
    stp     x2, x3, [x1, #BOX_FRAME_SYNDROME]
    mrs     x2, tpidr_el0
    str     x2, [x1, #BOX_FRAME_THREAD_WORD]
    box_vectors stp, x1

    // Back to the caller of `arch_run_box`, with its registers, its floating-point control and
    // status, its thread word and its interrupt mask. An interrupt left pending at EL0 is taken at
    // the MSR of DAIF, at EL1, through `interrupt_entry`, with the kernel's values already back.
    ldp     x9, x10, [sp, #SAVED_FLOATING_POINT]
    msr     fpcr, x9
    msr     fpsr, x10
    ldr     x9, [sp, #SAVED_THREAD_WORD]
    msr     tpidr_el0, x9
    kernel_saved ldp
    ldr     x9, [sp, #SAVED_MASKS]
    add     sp, sp, #SAVED_SIZE
    msr     daif, x9
    ret
    .size   box_exit, . - box_exit
