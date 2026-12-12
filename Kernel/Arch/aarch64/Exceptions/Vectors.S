// The exception vector table of EL1, and the fault path every one of its entries leads to.
//
// When the CPU takes an exception to EL1 it records the interrupted state in SPSR_EL1, the address
// to return to in ELR_EL1 and, for a synchronous exception, the cause in ESR_EL1; it masks every
// interrupt class and selects SP_EL1 (Arm DDI 0487 M.d, D1.4.2, R_DQXFW and R_WTXBY). Then it jumps
// to VBAR_EL1 plus an offset that depends on where the exception came from and of which kind it is
// (D1.4.1.6, R_RYXCL): 16 entries of 0x80 bytes each. The kernel runs at EL1 on SP_EL1, so it takes
// its own faults and Swift's traps through entry 4, at 0x200.
//
// Every entry is a fault for now: none of them is returned from. The entry puts its own index in
// x0 and branches to `fault_entry`, which reports the fault through `kernelFault` on a stack of its
// own. Nothing is saved, because nothing is resumed: the registers that say what happened are still
// in the CPU when `Machine.fault(vector:)` reads them.
//
// `Boot/boot.S` installs the table in VBAR_EL1 before it enters Swift.

#include "CPUState.h"

// The size of one entry: the offsets of R_RYXCL are 0x80 apart (Arm DDI 0487 M.d, D1.4.1.6). An
// entry's index, which the fault path reports, is its offset divided by this.
    .equ    VECTOR_SIZE, 0x80

// The table's alignment: VBAR_EL1 bits 10:0 are RES0, so the base is a multiple of 0x800
// (Arm DDI 0487 M.d, D24.2.213).
    .equ    VECTOR_TABLE_ALIGNMENT, 0x800

// The value of `arch_fault_in_progress` once a fault is being reported.
    .equ    FAULT_IN_PROGRESS, 1

// fault_vector: one entry of the table that hands its index to the fault path.
    .macro  fault_vector index
    .balign VECTOR_SIZE
    mov     x0, #\index
    b       fault_entry
    .endm

    .section .text.vectors, "ax"
    .balign VECTOR_TABLE_ALIGNMENT
    .global arch_vectors
    // A table of sixteen entry points, not one function, so its symbol is typed as data.
    .type   arch_vectors, %object

// arch_vectors: the table. Its rows follow R_RYXCL; each row's entries are synchronous, IRQ, FIQ
// and SError.
arch_vectors:
    // Taken from the current level while it uses SP_EL0. The kernel never selects SP_EL0.
    fault_vector 0
    fault_vector 1
    fault_vector 2
    fault_vector 3

    // Taken from the current level on SP_EL1: the kernel's own faults and traps, and its
    // interrupts, of which there are none while every interrupt stays masked.
    fault_vector 4
    fault_vector 5
    fault_vector 6
    fault_vector 7

    // Taken from a lower level in AArch64 state. Nothing runs below EL1 yet.
    fault_vector 8
    fault_vector 9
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
// Exception level: EL1, with every interrupt class masked by the exception entry.
// Reads: x0, the index of the entry that was taken; the flag `arch_fault_in_progress`; the linker
//   symbol __fault_stack_top.
// Clobbers: x1, x2, x29, x30, SP, and everything `kernelFault` uses.
// Stack: any on entry, and it is not used: the interrupted SP may be the cause (misaligned or
//   overflowed), so the report runs on the fault stack, from its top.
// Never returns.
    .type   fault_entry, %function
fault_entry:
    // A fault taken while a fault is being reported would otherwise repeat for ever: stop instead.
    adrp    x1, arch_fault_in_progress
    add     x1, x1, :lo12:arch_fault_in_progress
    ldr     x2, [x1]
    cbnz    x2, arch_halt
    mov     x2, #FAULT_IN_PROGRESS
    str     x2, [x1]

    // Switch to the fault stack, which is known to be good.
    adrp    x1, __fault_stack_top
    add     x1, x1, :lo12:__fault_stack_top
    mov     sp, x1

    // Report in Swift. A zero frame pointer and link register end a debugger's backtrace here, as
    // in `_start`. `kernelFault` never returns; if it did, the CPU stops for good.
    mov     x29, xzr
    mov     x30, xzr
    bl      kernelFault
    b       arch_halt
    .size   fault_entry, . - fault_entry

// Whether a fault is being reported: zero until the first fault, FAULT_IN_PROGRESS after. In `.bss`,
// so `_start` clears it before the table is installed.
    .section .bss.arch_fault_in_progress, "aw", %nobits
    .balign 8
    .type   arch_fault_in_progress, %object
arch_fault_in_progress:
    .skip   8
    .size   arch_fault_in_progress, . - arch_fault_in_progress
