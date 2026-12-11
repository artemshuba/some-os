// The kernel's entry point: the first instruction the CPU runs after QEMU loads the image.
//
// `_start` establishes what Swift code assumes already holds (interrupts masked, floating point
// usable, a stack, zeroed globals) and calls `kernelMain` in `Core` as early as it can. It relies
// only on what QEMU guarantees for a bare-metal ELF on the `virt` machine: AArch64 state at EL1,
// the MMU off, the PC at the ELF entry point and the image loaded at its link address. It assumes
// nothing about the general-purpose registers, which carry no arguments.

// The DAIFSet immediate that masks all four interrupt classes: D (8), A (4), I (2) and F (1).
// The immediate's bits 3:0 land on PSTATE bits 9:6, D A I F (QEMU 11.1.4
// target/arm/tcg/helper-a64.c, HELPER(msr_i_daifset); target/arm/cpu.h, PSTATE_D..PSTATE_F).
// Arm ARM (DDI 0487) not opened.
    .equ    DAIF_ALL_MASKED, 0xf

// CPACR_EL1.FPEN, bits 21:20: 0b11 lets EL0 and EL1 execute floating-point and SIMD instructions
// without trapping (QEMU 11.1.4 target/arm/internals.h, FIELD(CPACR_EL1, FPEN, 20, 2)). Every
// other CPACR_EL1 bit is left zero. Arm ARM (DDI 0487) not opened.
    .equ    CPACR_EL1_FPEN_SHIFT, 20
    .equ    CPACR_EL1_FPEN_NO_TRAP, 0x3
    .equ    CPACR_EL1_FP_ENABLED, CPACR_EL1_FPEN_NO_TRAP << CPACR_EL1_FPEN_SHIFT

// The SPSel immediate that makes SP name SP_ELx, the current level's own stack pointer, rather
// than SP_EL0 (QEMU 11.1.4 target/arm/tcg/translate-a64.c, trans_MSR_i_SPSEL masks the immediate
// with PSTATE_SP, bit 0). Arm ARM (DDI 0487) not opened.
    .equ    SPSEL_CURRENT_LEVEL, 1

// The width of one store while zeroing `.bss`. The linker script aligns both of its bounds to
// 16 bytes, so whole 8-byte words cover it exactly and no store is unaligned.
    .equ    BSS_STORE_BYTES, 8

    .section .text.boot, "ax"
    .global _start
    .type   _start, %function

// _start: the ELF entry point.
//
// Exception level: EL1, as QEMU starts a bare-metal image on `virt` with no EL2 or EL3. Checked
//   later, in Swift, by `Machine.verifyStartState`.
// Reads: no register; the linker symbols __stack_top, __bss_start and __bss_end.
// Clobbers: x0, x1, x29, x30, SP, DAIF, CPACR_EL1, SPSel.
// Stack: none on entry; installs the boot stack before step 4.
// Never returns.
_start:
    // Step 1: mask every interrupt class. QEMU resets with them masked; another loader might not,
    // and nothing can take an interrupt until the vector table exists.
    msr     daifset, #DAIF_ALL_MASKED

    // Step 2: stop floating-point and SIMD instructions from trapping. CPACR_EL1 resets to zero,
    // which traps them (QEMU 11.1.4 target/arm/helper.c, cpacr_reset writes 0), and compiled Swift
    // uses SIMD registers in ordinary code (a `ldr q0` within the first few instructions of
    // `kernelMain`). The ISB makes the new value apply to the next instruction.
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

    // Step 5: enter Swift. A zero frame pointer and link register end a debugger's backtrace
    // here (Arm AAPCS64, release 2026Q3, "The Frame Pointer": address zero ends the frame chain).
    // `kernelMain` never returns; if it did, the CPU stops for good.
2:  mov     x29, xzr
    mov     x30, xzr
    bl      kernelMain
    b       arch_halt

    .size   _start, . - _start
