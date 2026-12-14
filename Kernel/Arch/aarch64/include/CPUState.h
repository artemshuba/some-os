// Constants of the CPU's state that more than one assembly file uses.
//
// Included by `Boot/boot.S`, `Machine/cpu.S`, `Exceptions/Vectors.S` and `Threads/abandon.S`,
// which the Makefile assembles with this directory on the include path. It holds assembler directives, so it is for
// assembly only and is not part of the `ArchAssembly` module Swift imports.

#ifndef CPU_STATE_H
#define CPU_STATE_H

// The DAIFSet immediate that masks all four interrupt classes: D (8), A (4), I (2) and F (1).
// `MSR DAIFSet, #<imm>` sets PSTATE.D from bit 3 of the immediate, A from bit 2, I from bit 1 and F
// from bit 0 (Arm DDI 0487 M.d, C6.2.288, MSR (immediate), the PSTATEField_DAIFSet case), and those
// are bits 9:6 of DAIF (C5.2.3).
    .equ    DAIF_ALL_MASKED, 0xf

// The DAIF bits of SPSR_EL1 and of the DAIF register, 9:6 (Arm DDI 0487 M.d, C5.2.3 and
// C5.2.18): a saved PSTATE with these set returns with every class masked.
    .equ    DAIF_BITS, 0x3c0

// SPSR_EL1.M[0], the stack selector of the saved PSTATE: an exception return to EL1 with it set
// runs on SP_EL1, with it clear on SP_EL0 (Arm DDI 0487 M.d, C5.2.18).
    .equ    SPSR_STACK_SELECT, 0x1

// The SPSel values: 1 makes SP name SP_EL1, the kernel's stacks; 0 makes it name SP_EL0, which a
// typed domain's own code runs on (Arm DDI 0487 M.d, C5.2.19).
    .equ    SPSEL_KERNEL, 1
    .equ    SPSEL_OWN_CODE, 0

// The most cores the kernel takes, each numbered by its MPIDR_EL1.Aff0 below this (see
// `Machine+Cores.swift`). `MAX_CORES` in `Boot/kernel.ld` and `CoreIndex.limit` in Support repeat
// it; `make lint` checks that the three agree.
    .equ    MAX_CORES, 8

// MPIDR_EL1.Aff0, bits 7:0: the core's number within its cluster (Arm DDI 0487 M.d, D24.2.128).
    .equ    MPIDR_AFF0_MASK, 0xff

// The bytes of one word of a per-core array of words, indexed by a core's number.
    .equ    CORE_WORD_SHIFT, 3

#endif
