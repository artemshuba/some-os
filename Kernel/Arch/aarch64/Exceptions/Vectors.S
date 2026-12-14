// The exception vector table of EL1, and the two paths out of it: the fault path and the interrupt
// path.
//
// When the CPU takes an exception to EL1 it records the interrupted state in SPSR_EL1, the address
// to return to in ELR_EL1 and, for a synchronous exception, the cause in ESR_EL1; it masks every
// interrupt class and selects SP_EL1 (Arm DDI 0487 M.d, D1.4.2, R_DQXFW and R_WTXBY). Then it jumps
// to VBAR_EL1 plus an offset that depends on where the exception came from and of which kind it is
// (D1.4.1.6, R_RYXCL): 16 entries of 0x80 bytes each. The kernel runs at EL1 on SP_EL1, so it takes
// its own faults and Swift's traps through entry 4, at 0x200, and its interrupts through entry 5,
// at 0x280.
//
// - Entries 1 and 5 branch to `interrupt_entry`, which saves the interrupted code's registers on
//   SP_EL1, calls `kernelInterrupt`, restores them and returns to the interrupted instruction; or,
//   when `kernelInterrupt` says to preempt, returns to `arch_preempted` instead, which gives the CPU
//   away in thread context and then returns to the interrupted instruction. Entry 5 is the kernel's
//   own code, on SP_EL1; entry 1 a typed domain's own code, which runs on SP_EL0
//   (`Threads/abandon.S`): the exception entry selects SP_EL1, the thread's kernel stack.
// - Entries 8 and 9, a box's exceptions and interrupts at EL0, branch to `box_exit` in BoxEntry.S,
//   which returns to the box's kernel thread.
// - Every other entry is a fault, never returned from. It puts its own index in x0 and branches to
//   `fault_entry`, which reports the fault through `kernelFault` on a stack of its own. Nothing is
//   saved, because nothing is resumed: the registers that say what happened are still in the CPU
//   when `Machine.fault(vector:)` reads them.
//
// `Boot/boot.S` installs the table in VBAR_EL1 before it enters Swift.

#include "BoxFrame.h"
#include "CPUState.h"

// The size of one entry: the offsets of R_RYXCL are 0x80 apart (Arm DDI 0487 M.d, D1.4.1.6). An
// entry's index, which the fault path reports, is its offset divided by this.
    .equ    VECTOR_SIZE, 0x80

// The table's alignment: VBAR_EL1 bits 10:0 are RES0, so the base is a multiple of 0x800
// (Arm DDI 0487 M.d, D24.2.213).
    .equ    VECTOR_TABLE_ALIGNMENT, 0x800

// The value of a core's word of `arch_fault_in_progress` once a fault is being reported on it.
    .equ    FAULT_IN_PROGRESS, 1

// The interrupt frame: what `interrupt_entry` saves of the interrupted code, on that code's stack.
// Its layout is private to this file; no Swift code reads it. Offsets are from SP after the frame
// is made. Every pair starts on a 16-byte boundary; only the SIMD pairs need it (see below), the
// others are placed so for a regular layout.
//
//   0    x0 ... x29, in pairs                 240 bytes
//   240  x30, SP_EL0                           16 bytes
//   256  ELR_EL1, SPSR_EL1                     16 bytes
//   272  FPCR, FPSR                            16 bytes
//   288  q0 ... q31, in pairs                 512 bytes
//   800  the end
    .equ    GENERAL_REGISTER_BYTES, 8
    .equ    VECTOR_REGISTER_BYTES, 16
    .equ    FRAME_GENERAL, 0
    .equ    FRAME_LINK_REGISTER, FRAME_GENERAL + 30 * GENERAL_REGISTER_BYTES
    .equ    FRAME_OWN_CODE_STACK, FRAME_LINK_REGISTER + GENERAL_REGISTER_BYTES
    .equ    FRAME_EXCEPTION_STATE, FRAME_LINK_REGISTER + 2 * GENERAL_REGISTER_BYTES
    .equ    FRAME_FLOATING_POINT_STATE, FRAME_EXCEPTION_STATE + 2 * GENERAL_REGISTER_BYTES
    .equ    FRAME_VECTORS, FRAME_FLOATING_POINT_STATE + 2 * GENERAL_REGISTER_BYTES
    .equ    FRAME_SIZE, FRAME_VECTORS + 32 * VECTOR_REGISTER_BYTES

// The stack pointer's alignment. With SP alignment checking on, a load or store through an SP whose
// bits 3:0 are not zero faults (Arm DDI 0487 M.d, D1.4.10.2, R_RRDMXG and R_TFVSM); compiled code
// keeps SP aligned to it, and the frame keeps it so by being a multiple of it.
    .equ    STACK_ALIGNMENT, 16

    .if     FRAME_SIZE % STACK_ALIGNMENT
    .error  "the interrupt frame must be a multiple of 16 bytes"
    .endif

// Each SIMD register is stored as a 16-byte element at a 16-byte aligned offset of the 16-byte
// aligned SP. The stacks are Normal memory, where an unaligned store would not fault (Arm DDI
// 0487 M.d, B2.8.2), but the frame keeps every element aligned so it does not depend on that. The
// other fields are 8-byte elements at multiples of GENERAL_REGISTER_BYTES, aligned by construction.
    .if     FRAME_VECTORS % VECTOR_REGISTER_BYTES
    .error  "the SIMD registers of the interrupt frame must start 16-byte aligned"
    .endif

// return_through_frame: restores the interrupt frame at SP and returns to the instruction it names.
// The system registers come first, while x0 and x1 are still free to carry them; the exception
// return restores PSTATE, interrupt masks and stack selector included, from SPSR_EL1. SP_EL0 comes
// back too: the frame may have waited while other threads ran, and a domain's own code or a box
// changed it. Every class must be masked.
    .macro  return_through_frame
    ldr     x0, [sp, #FRAME_OWN_CODE_STACK]
    msr     sp_el0, x0
    ldp     x0, x1, [sp, #FRAME_FLOATING_POINT_STATE]
    msr     fpcr, x0
    msr     fpsr, x1
    ldp     x0, x1, [sp, #FRAME_EXCEPTION_STATE]
    msr     elr_el1, x0
    msr     spsr_el1, x1
    frame_registers ldp, ldr
    add     sp, sp, #FRAME_SIZE
    eret
    .endm

// fault_vector: one entry of the table that hands its index to the fault path.
    .macro  fault_vector index
    .balign VECTOR_SIZE
    mov     x0, #\index
    b       fault_entry
    .endm

// box_vector: one entry of the table that leaves a box with `reason` in x0. The box's x0 and x1 go
// below SP first, for `box_exit` to store in the box frame.
    .macro  box_vector reason
    .balign VECTOR_SIZE
    stp     x0, x1, [sp, #-16]!
    mov     x0, #\reason
    b       box_exit
    .endm

// frame_registers: every general-purpose and SIMD register of the interrupt frame, each at its
// offset. `interrupt_entry` expands it with `stp, str` to save them, and `return_through_frame`
// with `ldp, ldr` to restore them, so the two lists cannot disagree. `pair` takes two registers,
// `single` one.
    .macro  frame_registers pair, single
    \pair   x0, x1, [sp, #(FRAME_GENERAL + 0 * GENERAL_REGISTER_BYTES)]
    \pair   x2, x3, [sp, #(FRAME_GENERAL + 2 * GENERAL_REGISTER_BYTES)]
    \pair   x4, x5, [sp, #(FRAME_GENERAL + 4 * GENERAL_REGISTER_BYTES)]
    \pair   x6, x7, [sp, #(FRAME_GENERAL + 6 * GENERAL_REGISTER_BYTES)]
    \pair   x8, x9, [sp, #(FRAME_GENERAL + 8 * GENERAL_REGISTER_BYTES)]
    \pair   x10, x11, [sp, #(FRAME_GENERAL + 10 * GENERAL_REGISTER_BYTES)]
    \pair   x12, x13, [sp, #(FRAME_GENERAL + 12 * GENERAL_REGISTER_BYTES)]
    \pair   x14, x15, [sp, #(FRAME_GENERAL + 14 * GENERAL_REGISTER_BYTES)]
    \pair   x16, x17, [sp, #(FRAME_GENERAL + 16 * GENERAL_REGISTER_BYTES)]
    \pair   x18, x19, [sp, #(FRAME_GENERAL + 18 * GENERAL_REGISTER_BYTES)]
    \pair   x20, x21, [sp, #(FRAME_GENERAL + 20 * GENERAL_REGISTER_BYTES)]
    \pair   x22, x23, [sp, #(FRAME_GENERAL + 22 * GENERAL_REGISTER_BYTES)]
    \pair   x24, x25, [sp, #(FRAME_GENERAL + 24 * GENERAL_REGISTER_BYTES)]
    \pair   x26, x27, [sp, #(FRAME_GENERAL + 26 * GENERAL_REGISTER_BYTES)]
    \pair   x28, x29, [sp, #(FRAME_GENERAL + 28 * GENERAL_REGISTER_BYTES)]
    \single x30, [sp, #FRAME_LINK_REGISTER]
    \pair   q0, q1, [sp, #(FRAME_VECTORS + 0 * VECTOR_REGISTER_BYTES)]
    \pair   q2, q3, [sp, #(FRAME_VECTORS + 2 * VECTOR_REGISTER_BYTES)]
    \pair   q4, q5, [sp, #(FRAME_VECTORS + 4 * VECTOR_REGISTER_BYTES)]
    \pair   q6, q7, [sp, #(FRAME_VECTORS + 6 * VECTOR_REGISTER_BYTES)]
    \pair   q8, q9, [sp, #(FRAME_VECTORS + 8 * VECTOR_REGISTER_BYTES)]
    \pair   q10, q11, [sp, #(FRAME_VECTORS + 10 * VECTOR_REGISTER_BYTES)]
    \pair   q12, q13, [sp, #(FRAME_VECTORS + 12 * VECTOR_REGISTER_BYTES)]
    \pair   q14, q15, [sp, #(FRAME_VECTORS + 14 * VECTOR_REGISTER_BYTES)]
    \pair   q16, q17, [sp, #(FRAME_VECTORS + 16 * VECTOR_REGISTER_BYTES)]
    \pair   q18, q19, [sp, #(FRAME_VECTORS + 18 * VECTOR_REGISTER_BYTES)]
    \pair   q20, q21, [sp, #(FRAME_VECTORS + 20 * VECTOR_REGISTER_BYTES)]
    \pair   q22, q23, [sp, #(FRAME_VECTORS + 22 * VECTOR_REGISTER_BYTES)]
    \pair   q24, q25, [sp, #(FRAME_VECTORS + 24 * VECTOR_REGISTER_BYTES)]
    \pair   q26, q27, [sp, #(FRAME_VECTORS + 26 * VECTOR_REGISTER_BYTES)]
    \pair   q28, q29, [sp, #(FRAME_VECTORS + 28 * VECTOR_REGISTER_BYTES)]
    \pair   q30, q31, [sp, #(FRAME_VECTORS + 30 * VECTOR_REGISTER_BYTES)]
    .endm

    .section .text.vectors, "ax"
    .balign VECTOR_TABLE_ALIGNMENT
    .global arch_vectors
    // A table of sixteen entry points, not one function, so its symbol is typed as data.
    .type   arch_vectors, %object

// arch_vectors: the table. Its rows follow R_RYXCL; each row's entries are synchronous, IRQ, FIQ
// and SError.
arch_vectors:
    // Taken from the current level while it uses SP_EL0: a typed domain's own code. Its faults go
    // to the fault path, as the kernel's do, and its interrupts to the interrupt path; the entry
    // has selected SP_EL1 for both.
    fault_vector 0
    .balign VECTOR_SIZE
    b       interrupt_entry
    fault_vector 2
    fault_vector 3

    // Taken from the current level on SP_EL1: the kernel's own faults and traps, its interrupts,
    // and the FIQs and SErrors it keeps masked.
    fault_vector 4
    .balign VECTOR_SIZE
    b       interrupt_entry
    fault_vector 6
    fault_vector 7

    // Taken from a box at EL0: its supervisor calls and faults, and its interrupts. Both leave the
    // box through `box_exit` (BoxEntry.S), which returns to the box's thread. FIQs and SErrors stay
    // faults, as at EL1.
    box_vector BOX_STOPPED_SYNCHRONOUS
    box_vector BOX_STOPPED_INTERRUPT
    fault_vector 10
    fault_vector 11

    // Taken from a lower level in AArch32 state.
    fault_vector 12
    fault_vector 13
    fault_vector 14
    fault_vector 15

    // Pad the last entry to its full size, so the table is 16 whole entries, 2 KiB.
    .balign VECTOR_SIZE
    .size   arch_vectors, . - arch_vectors

// fault_entry: reports an exception the kernel does not return from.
//
// Each core has its own flag and its own fault stack, found by its number, MPIDR_EL1.Aff0, which
// is below MAX_CORES on every core the kernel runs (`Machine+Cores.swift` checks it before a core
// starts, and `Machine.verifyStartState` on the boot core). So a fault on one core never finds
// another's report in progress or overwrites its stack.
//
// Exception level: EL1, with every interrupt class masked by the exception entry.
// Reads: x0, the index of the entry that was taken; MPIDR_EL1; the core's word of
//   `arch_fault_in_progress`; the linker symbols __fault_stacks_start and __fault_stack_stride.
// Clobbers: x1, x2, x3, x29, x30, SP, and everything `kernelFault` uses.
// Stack: any on entry, and it is not used: the interrupted SP may be the cause (misaligned or
//   overflowed), so the report runs on the core's fault stack, from its top.
// Never returns.
    .type   fault_entry, %function
fault_entry:
    // A fault taken while a fault is being reported on this core would otherwise repeat for ever:
    // stop instead.
    mrs     x1, mpidr_el1
    and     x1, x1, #MPIDR_AFF0_MASK
    adrp    x2, arch_fault_in_progress
    add     x2, x2, :lo12:arch_fault_in_progress
    add     x2, x2, x1, lsl #CORE_WORD_SHIFT
    ldr     x3, [x2]
    cbnz    x3, arch_halt
    mov     x3, #FAULT_IN_PROGRESS
    str     x3, [x2]

    // Switch to the core's fault stack, which is known to be good: core n's top is n + 1 strides
    // above the first stack's guard (`Boot/kernel.ld`).
    add     x1, x1, #1
    ldr     x3, =__fault_stack_stride
    adrp    x2, __fault_stacks_start
    add     x2, x2, :lo12:__fault_stacks_start
    madd    x2, x1, x3, x2
    mov     sp, x2

    // Report in Swift. A zero frame pointer and link register end a debugger's backtrace here, as
    // in `_start`. `kernelFault` never returns; if it did, the CPU stops for good.
    mov     x29, xzr
    mov     x30, xzr
    bl      kernelFault
    b       arch_halt

    .ltorg
    .size   fault_entry, . - fault_entry

// interrupt_entry: serves an IRQ taken from the kernel's own code and returns to it.
//
// Exception level: EL1, with every interrupt class masked by the exception entry, which also left
//   the interrupted code's return address in ELR_EL1 and its PSTATE in SPSR_EL1.
// Reads: every general-purpose and SIMD register, ELR_EL1, SPSR_EL1, FPCR and FPSR, all as the
//   interrupted code left them.
// Clobbers: nothing the interrupted code can see. Every register above is saved at entry and
//   restored at exit from the same offset of the frame, `kernelInterrupt` may change any of them in
//   between, and the exception return restores PSTATE, interrupt masks included, from SPSR_EL1.
// Stack: SP_EL1, 16-byte aligned: the interrupted kernel code's stack, or, for a domain's own code
//   on SP_EL0, its thread's kernel stack. Uses FRAME_SIZE bytes below that SP, and leaves SP as it
//   found it. A frame pushed past the boot stack's bottom
//   lands in its unmapped guard page (`Boot/kernel.ld`) and faults; the fault is reported on the
//   fault stack as an overflow of the boot stack.
// Returns to the interrupted instruction through ERET (Arm DDI 0487 M.d, D1.4.4.1, R_BWCFK).
    .type   interrupt_entry, %function
interrupt_entry:
    // Save everything, not only the registers a C function may change: the compiler uses SIMD
    // registers in any Swift function, and one rule leaves no table to get wrong.
    sub     sp, sp, #FRAME_SIZE
    frame_registers stp, str

    // Save the state the exception entry recorded, and the floating-point control and status,
    // through x0 and x1, which are saved already. A second exception would overwrite ELR_EL1 and
    // SPSR_EL1; none can be taken while every class stays masked, but a fault in the handler ends
    // in `kernelFault`, which does not return here.
    mrs     x0, elr_el1
    mrs     x1, spsr_el1
    stp     x0, x1, [sp, #FRAME_EXCEPTION_STATE]
    mrs     x0, fpcr
    mrs     x1, fpsr
    stp     x0, x1, [sp, #FRAME_FLOATING_POINT_STATE]
    mrs     x0, sp_el0
    str     x0, [sp, #FRAME_OWN_CODE_STACK]

    // Serve the interrupt in Swift, with interrupts still masked. It returns whether to preempt the
    // interrupted code.
    bl      kernelInterrupt
    cbnz    w0, 1f
    return_through_frame

    // Preempt: end the exception, but return to `arch_preempted`, in thread context with every
    // class masked, on SP_EL1 with the frame left where it is; it returns to the interrupted code
    // later, with the stack selector the frame saved.
1:  adr     x0, arch_preempted
    msr     elr_el1, x0
    ldr     x1, [sp, #(FRAME_EXCEPTION_STATE + GENERAL_REGISTER_BYTES)]
    orr     x1, x1, #DAIF_BITS
    orr     x1, x1, #SPSR_STACK_SELECT
    msr     spsr_el1, x1
    eret
    .size   interrupt_entry, . - interrupt_entry

// arch_preempted: gives the CPU away from preempted code, then returns to it.
//
// Reached only by the exception return of `interrupt_entry`, never called: the exception has
// ended, so this is the preempted thread's own context, on its kernel stack (SP_EL1), below the
// interrupt frame. No AArch64 code keeps data below SP, so nothing of the preempted code lies
// there.
//
// Exception level: EL1, thread context, entered with every interrupt class masked.
// Reads: the interrupt frame at SP. Calls `kernelPreempted` with every class masked; it unmasks
//   them only while it is kernel code, which no tick preempts, so a tick cannot preempt the code
//   again before this returns to it. It may switch threads, or never return: it abandons the
//   preempted job when the domain is being stopped.
// Returns to the interrupted instruction through ERET, with everything the frame holds, interrupt
//   masks included.
    .section .text.arch_preempted, "ax"
    .global arch_preempted
    .type   arch_preempted, %function
arch_preempted:
    bl      kernelPreempted
    return_through_frame
    .size   arch_preempted, . - arch_preempted

// Whether a fault is being reported, one word for each core, by its number: zero until the core's
// first fault, FAULT_IN_PROGRESS after, and zero again when a contained fault abandons a domain's
// code (`Threads/abandon.S`). Only its own core reads or writes a word. In `.bss`, so `_start` clears
// it before the table is installed.
    .section .bss.arch_fault_in_progress, "aw", %nobits
    .global arch_fault_in_progress
    .balign 8
    .type   arch_fault_in_progress, %object
arch_fault_in_progress:
    .skip   MAX_CORES << CORE_WORD_SHIFT
    .size   arch_fault_in_progress, . - arch_fault_in_progress
