// Constants of the CPU's state that more than one assembly file uses.
//
// Included by `Boot/boot.S`, `Machine/cpu.S` and `Exceptions/Vectors.S`, which the Makefile
// assembles with this directory on the include path. It holds assembler directives, so it is for
// assembly only and is not part of the `ArchAssembly` module Swift imports.

#ifndef CPU_STATE_H
#define CPU_STATE_H

// The DAIFSet immediate that masks all four interrupt classes: D (8), A (4), I (2) and F (1).
// `MSR DAIFSet, #<imm>` sets PSTATE.D from bit 3 of the immediate, A from bit 2, I from bit 1 and F
// from bit 0 (Arm DDI 0487 M.d, C6.2.288, MSR (immediate), the PSTATEField_DAIFSet case), and those
// are bits 9:6 of DAIF (C5.2.3).
    .equ    DAIF_ALL_MASKED, 0xf

#endif
