// The CPU operations Swift cannot express, and the linker's addresses as data Swift can read.
//
// Every routine here follows the C calling convention (Arm AAPCS64) and is declared in
// `include/ArchAssembly.h`, through which only the `Arch` module calls it.

// The DAIFSet immediate that masks all four interrupt classes: D (8), A (4), I (2) and F (1).
// The immediate's bits 3:0 land on PSTATE bits 9:6, D A I F (QEMU 11.1.4
// target/arm/tcg/helper-a64.c, HELPER(msr_i_daifset); target/arm/cpu.h, PSTATE_D..PSTATE_F).
// Arm ARM (DDI 0487) not opened. `boot.S` defines the same value for its first step.
    .equ    DAIF_ALL_MASKED, 0xf

// CurrentEL.EL, bits 3:2: the exception level the CPU executes at (QEMU 11.1.4
// target/arm/tcg/translate-a64.c, ARM_CP_CURRENTEL reads as `el << 2`). Arm ARM (DDI 0487) not
// opened.
    .equ    CURRENTEL_EL_SHIFT, 2
    .equ    CURRENTEL_EL_WIDTH, 2

// The immediate of an HVC that follows the SMC Calling Convention: zero (Linux
// include/linux/arm-smccc.h, SMCCC_HVC_INST is "hvc #0"; QEMU 11.1.4 ignores it when it handles
// the call as PSCI). SMCCC (Arm DEN 0028) not opened.
    .equ    SMCCC_HVC_IMMEDIATE, 0

// arch_current_el: returns the current exception level, 0 to 3.
//
// Exception level: EL1 or higher; CurrentEL cannot be read at EL0.
// Reads: CurrentEL. Returns: x0, the level. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_current_el, "ax"
    .global arch_current_el
    .type   arch_current_el, %function
arch_current_el:
    mrs     x0, CurrentEL
    ubfx    x0, x0, #CURRENTEL_EL_SHIFT, #CURRENTEL_EL_WIDTH
    ret
    .size   arch_current_el, . - arch_current_el

// arch_hvc: makes a hypervisor call with up to three arguments and returns the first result.
//
// Exception level: EL1. On QEMU's `virt` machine without EL2, QEMU handles the call itself as
//   PSCI.
// Reads: x0, the function identifier; x1-x3, its arguments. Returns: x0, the result.
// Clobbers: x0-x17, the range the SMC Calling Convention lets the callee change (Arm DEN 0028;
//   not opened, so the range is unverified here). All of them are caller-saved or temporaries
//   under AAPCS64 (release 2026Q3, Table 2), so a C or Swift caller loses nothing.
// Stack: none of its own.
    .section .text.arch_hvc, "ax"
    .global arch_hvc
    .type   arch_hvc, %function
arch_hvc:
    hvc     #SMCCC_HVC_IMMEDIATE
    ret
    .size   arch_hvc, . - arch_hvc

// arch_halt: stops this CPU for good.
//
// Exception level: any.
// Reads: nothing. Clobbers: DAIF.
// Stack: none. Never returns.
    .section .text.arch_halt, "ax"
    .global arch_halt
    .type   arch_halt, %function
arch_halt:
    // Mask every interrupt class, so the wait below cannot end in a handler.
    msr     daifset, #DAIF_ALL_MASKED

    // Wait for an event that, with everything masked, only a debugger or a reset brings. WFI may
    // still return early, so it sits in a loop.
1:  wfi
    b       1b
    .size   arch_halt, . - arch_halt

// The bounds of the kernel's image and boot stack as the linker placed them, stored as 64-bit
// words so Swift can read them as ordinary constants. `Machine/MemoryMap.swift` is their only
// reader; `Boot/kernel.ld` defines the symbols they hold.
    .section .rodata.arch_linker_addresses, "a"
    .balign 8

    .global arch_kernel_image_start
    .type   arch_kernel_image_start, %object
arch_kernel_image_start:
    .quad   __kernel_start
    .size   arch_kernel_image_start, . - arch_kernel_image_start

    .global arch_kernel_image_end
    .type   arch_kernel_image_end, %object
arch_kernel_image_end:
    .quad   __kernel_end
    .size   arch_kernel_image_end, . - arch_kernel_image_end

    .global arch_boot_stack_bottom
    .type   arch_boot_stack_bottom, %object
arch_boot_stack_bottom:
    .quad   __stack_bottom
    .size   arch_boot_stack_bottom, . - arch_boot_stack_bottom

    .global arch_boot_stack_top
    .type   arch_boot_stack_top, %object
arch_boot_stack_top:
    .quad   __stack_top
    .size   arch_boot_stack_top, . - arch_boot_stack_top
