// The CPU operations Swift cannot express, and the linker's addresses as data Swift can read.
//
// Every routine here follows the C calling convention (Arm AAPCS64) and is declared in
// `include/ArchAssembly.h`, through which only the `Arch` module calls it.

#include "CPUState.h"

// CurrentEL.EL, bits 3:2: the exception level the CPU executes at (Arm DDI 0487 M.d, C5.2.2).
    .equ    CURRENTEL_EL_SHIFT, 2
    .equ    CURRENTEL_EL_WIDTH, 2

// The immediate of an HVC that follows the SMC Calling Convention: every compliant call uses zero
// (Arm DEN 0028 1.7, 2.10).
    .equ    SMCCC_HVC_IMMEDIATE, 0

// The immediate of an SMC that follows the SMC Calling Convention: zero, as for HVC; nonzero SMC
// immediates are reserved (Arm DEN 0028 1.7, 2.10).
    .equ    SMCCC_SMC_IMMEDIATE, 0

// The DAIFClr immediate that unmasks IRQs and nothing else: bit 1 of the immediate clears PSTATE.I
// (Arm DDI 0487 M.d, C6.2.288, MSR (immediate), the PSTATEField_DAIFClr case; C5.2.3). D, A and F
// stay masked.
    .equ    DAIF_IRQ, 0x2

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

// arch_read_floating_point_control, arch_read_floating_point_status, arch_read_thread_word: return
// FPCR, FPSR and TPIDR_EL0, the registers a box can set that the kernel has too.
//
// Exception level: EL1, with FP and SIMD enabled at EL1 (CPACR_EL1.FPEN).
// Reads: the register. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_read_floating_point_control, "ax"
    .global arch_read_floating_point_control
    .type   arch_read_floating_point_control, %function
arch_read_floating_point_control:
    mrs     x0, fpcr
    ret
    .size   arch_read_floating_point_control, . - arch_read_floating_point_control

    .section .text.arch_read_floating_point_status, "ax"
    .global arch_read_floating_point_status
    .type   arch_read_floating_point_status, %function
arch_read_floating_point_status:
    mrs     x0, fpsr
    ret
    .size   arch_read_floating_point_status, . - arch_read_floating_point_status

    .section .text.arch_read_thread_word, "ax"
    .global arch_read_thread_word
    .type   arch_read_thread_word, %function
arch_read_thread_word:
    mrs     x0, tpidr_el0
    ret
    .size   arch_read_thread_word, . - arch_read_thread_word

// arch_hvc: makes a hypervisor call with up to three arguments and returns the first result.
//
// Exception level: EL1. On QEMU's `virt` machine without EL2, QEMU handles the call itself as
//   PSCI.
// Reads: x0, the function identifier; x1-x3, its arguments. Returns: x0, the result.
// Clobbers: x0-x17. The SMC Calling Convention lets a call change x0-x3, and x4-x17 too under
//   SMCCC 1.0, which made them scratch registers; later versions preserve them unless they carry
//   results (Arm DEN 0028 1.7, 3.1, Table 3-1). x0-x17 covers every version. All of them are
//   caller-saved or temporaries under AAPCS64 (release 2026Q3, Table 2), so a C or Swift caller
//   loses nothing.
// Stack: none of its own.
    .section .text.arch_hvc, "ax"
    .global arch_hvc
    .type   arch_hvc, %function
arch_hvc:
    hvc     #SMCCC_HVC_IMMEDIATE
    ret
    .size   arch_hvc, . - arch_hvc

// arch_smc: makes a secure monitor call with up to three arguments and returns the first result.
// The conduit for firmware served from EL3 (Arm DEN 0028 1.7, 2.5.3, Table 2-2).
//
// Exception level: EL1. The call is taken to EL3, or to EL2 when HCR_EL2.TSC traps it; on a CPU
//   without EL3 that is not trapped, or with SCR_EL3.SMD set, the instruction is UNDEFINED and the
//   CPU takes an exception to EL1 instead (Arm DDI 0487 M.d, C6.2.372). Never executed under QEMU:
//   its `virt` machine without EL3 or EL2 names HVC.
// Reads: x0, the function identifier; x1-x3, its arguments. Returns: x0, the result.
// Clobbers: x0-x17, for the reasons given at arch_hvc: the register rules of the SMC Calling
//   Convention are the same for both conduits (Arm DEN 0028 1.7, 3.1, Table 3-1).
// Stack: none of its own.
    .section .text.arch_smc, "ax"
    .global arch_smc
    .type   arch_smc, %function
arch_smc:
    smc     #SMCCC_SMC_IMMEDIATE
    ret
    .size   arch_smc, . - arch_smc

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

// arch_irqs_masked: reads the IRQ mask without changing the state it observes.
//
// Exception level: EL1. Reads DAIF.I, bit 7 (Arm DDI 0487 M.d, C5.2.3).
// Returns x0, one if masked, zero otherwise. Clobbers x0. No stack or memory access.
    .equ    DAIF_I_SHIFT, 7
    .section .text.arch_irqs_masked, "ax"
    .global arch_irqs_masked
    .type   arch_irqs_masked, %function
arch_irqs_masked:
    mrs     x0, daif
    ubfx    x0, x0, #DAIF_I_SHIFT, #1
    ret
    .size   arch_irqs_masked, . - arch_irqs_masked

// arch_mask_interrupts: masks every interrupt class on this CPU.
//
// Exception level: EL1.
// Reads: nothing. Clobbers: DAIF.
// Stack: none.
    .section .text.arch_mask_interrupts, "ax"
    .global arch_mask_interrupts
    .type   arch_mask_interrupts, %function
arch_mask_interrupts:
    msr     daifset, #DAIF_ALL_MASKED
    ret
    .size   arch_mask_interrupts, . - arch_mask_interrupts

// arch_unmask_interrupts: lets this CPU take IRQs.
//
// Exception level: EL1.
// Reads: nothing. Clobbers: DAIF.I. A write to PSTATE takes effect in program order, with no barrier
//   (Arm DDI 0487 M.d, C5.1.3), so an IRQ already pending is taken right after this instruction.
// Stack: none.
    .section .text.arch_unmask_interrupts, "ax"
    .global arch_unmask_interrupts
    .type   arch_unmask_interrupts, %function
arch_unmask_interrupts:
    msr     daifclr, #DAIF_IRQ
    ret
    .size   arch_unmask_interrupts, . - arch_unmask_interrupts

// arch_wait_for_interrupt: waits until an interrupt is pending, or for no reason at all.
//
// A pending interrupt wakes WFI even while it is masked, and is then not taken; the CPU may also
// leave the wait for any reason, or treat WFI as doing nothing (Arm DDI 0487 M.d, D1.7.2, R_VRLPB,
// R_NLVGY and I_MFLXH). The caller checks why it woke.
//
// Exception level: EL1. WFI at EL1 is not trapped while no EL2 or EL3 traps it (D1.7.2, I_CHMWP).
// Reads: nothing. Clobbers: nothing.
// Stack: none.
    .section .text.arch_wait_for_interrupt, "ax"
    .global arch_wait_for_interrupt
    .type   arch_wait_for_interrupt, %function
arch_wait_for_interrupt:
    wfi
    ret
    .size   arch_wait_for_interrupt, . - arch_wait_for_interrupt

// arch_pause_while_spinning: YIELD, the hint that the code waits in a spin loop, so that the PE
// may give its time to other work (Arm DDI 0487 M.d, C6.2.508 and B1.5.3). It changes nothing the
// code can see.
//
// Exception level: EL1.
// Reads: nothing. Clobbers: nothing.
// Stack: none.
    .section .text.arch_pause_while_spinning, "ax"
    .global arch_pause_while_spinning
    .type   arch_pause_while_spinning, %function
arch_pause_while_spinning:
    yield
    ret
    .size   arch_pause_while_spinning, . - arch_pause_while_spinning

// arch_counter_frequency: returns CNTFRQ_EL0, how many times a second the system counter advances.
// Its bits 31:0 hold the frequency in Hz; bits 63:32 are RES0 (Arm DDI 0487 M.d, D24.10.1).
//
// Exception level: EL1.
// Reads: CNTFRQ_EL0. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_counter_frequency, "ax"
    .global arch_counter_frequency
    .type   arch_counter_frequency, %function
arch_counter_frequency:
    mrs     x0, cntfrq_el0
    ret
    .size   arch_counter_frequency, . - arch_counter_frequency

// arch_virtual_count: returns CNTVCT_EL0, the virtual count (Arm DDI 0487 M.d, D24.10.26).
//
// A read of the counter may happen out of order with earlier instructions, though not before the
// last context synchronization event (D24.1.2.2). The ISB is that event: the count is read after
// everything before the call, so a sleep's start is never read early, which would let the sleep
// end early.
//
// Exception level: EL1.
// Reads: CNTVCT_EL0. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_virtual_count, "ax"
    .global arch_virtual_count
    .type   arch_virtual_count, %function
arch_virtual_count:
    isb
    mrs     x0, cntvct_el0
    ret
    .size   arch_virtual_count, . - arch_virtual_count

// arch_virtual_timer_deadline: returns CNTV_CVAL_EL0, the count at which the calling core's EL1
// virtual timer's condition is met (Arm DDI 0487 M.d, D24.10.29). Each core has its own.
//
// Exception level: EL1.
// Reads: CNTV_CVAL_EL0. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_virtual_timer_deadline, "ax"
    .global arch_virtual_timer_deadline
    .type   arch_virtual_timer_deadline, %function
arch_virtual_timer_deadline:
    mrs     x0, cntv_cval_el0
    ret
    .size   arch_virtual_timer_deadline, . - arch_virtual_timer_deadline

// arch_set_virtual_timer_deadline: writes CNTV_CVAL_EL0, the count at which the EL1 virtual timer's
// condition is met (Arm DDI 0487 M.d, D24.10.29; D12.2.4.1).
//
// The ISB makes the write take effect before anything after it (D24.1.2.2): the interrupt handler
// moves the deadline to withdraw the timer's interrupt, and that must be done before it ends the
// interrupt at the controller.
//
// Exception level: EL1.
// Reads: x0, the deadline. Clobbers: CNTV_CVAL_EL0.
// Stack: none.
    .section .text.arch_set_virtual_timer_deadline, "ax"
    .global arch_set_virtual_timer_deadline
    .type   arch_set_virtual_timer_deadline, %function
arch_set_virtual_timer_deadline:
    msr     cntv_cval_el0, x0
    isb
    ret
    .size   arch_set_virtual_timer_deadline, . - arch_set_virtual_timer_deadline

// arch_set_virtual_timer_control: writes CNTV_CTL_EL0, which enables the EL1 virtual timer (bit 0,
// ENABLE) and masks its interrupt (bit 1, IMASK) (Arm DDI 0487 M.d, D24.10.28).
//
// The ISB makes the write take effect before anything after it (D24.1.2.2).
//
// Exception level: EL1.
// Reads: x0, the control value. Clobbers: CNTV_CTL_EL0.
// Stack: none.
    .section .text.arch_set_virtual_timer_control, "ax"
    .global arch_set_virtual_timer_control
    .type   arch_set_virtual_timer_control, %function
arch_set_virtual_timer_control:
    msr     cntv_ctl_el0, x0
    isb
    ret
    .size   arch_set_virtual_timer_control, . - arch_set_virtual_timer_control

// arch_fault_syndrome: returns ESR_EL1, which says why the last synchronous exception or SError
// taken to EL1 was taken (Arm DDI 0487 M.d, D24.2.44).
//
// Exception level: EL1.
// Reads: ESR_EL1. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_fault_syndrome, "ax"
    .global arch_fault_syndrome
    .type   arch_fault_syndrome, %function
arch_fault_syndrome:
    mrs     x0, esr_el1
    ret
    .size   arch_fault_syndrome, . - arch_fault_syndrome

// arch_fault_address: returns FAR_EL1, the address whose access caused the last abort taken to EL1,
// valid only when the syndrome says so (Arm DDI 0487 M.d, D24.2.47).
//
// Exception level: EL1.
// Reads: FAR_EL1. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_fault_address, "ax"
    .global arch_fault_address
    .type   arch_fault_address, %function
arch_fault_address:
    mrs     x0, far_el1
    ret
    .size   arch_fault_address, . - arch_fault_address

// arch_fault_return_address: returns ELR_EL1, the address the last exception taken to EL1 would
// return to: for a synchronous exception, the instruction that caused it (Arm DDI 0487 M.d, C5.2.5;
// D1.4.2, R_DQXFW).
//
// Exception level: EL1.
// Reads: ELR_EL1. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_fault_return_address, "ax"
    .global arch_fault_return_address
    .type   arch_fault_return_address, %function
arch_fault_return_address:
    mrs     x0, elr_el1
    ret
    .size   arch_fault_return_address, . - arch_fault_return_address

// arch_selftest_fault: make the original stack unusable before taking a deliberate data abort.
// If the vector fails to switch stacks, the fault handler cannot report the original fault.
// arch_selftest_load marks the exact instruction whose address the boot test expects in ELR.
//
// Exception level: EL1, interrupts masked.
// Reads: x0, an aligned unmapped address. Returns: w0 only if the read succeeds unexpectedly.
// Clobbers: x0, x1. Stack: no accesses. Restore SP before returning in the unexpected case.
    .section .text.arch_selftest_fault, "ax"
    .global arch_selftest_fault
    .type   arch_selftest_fault, %function
arch_selftest_fault:
    mov     x1, sp
    mov     sp, x0
    .global arch_selftest_load
arch_selftest_load:
    ldrb    w0, [x0]
    mov     sp, x1
    ret
    .size   arch_selftest_fault, . - arch_selftest_fault

// arch_system_control: returns SCTLR_EL1, which says whether translation, the caches and WXN are
// on (Arm DDI 0487 M.d, D24.2.174).
//
// Exception level: EL1.
// Reads: SCTLR_EL1. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_system_control, "ax"
    .global arch_system_control
    .type   arch_system_control, %function
arch_system_control:
    mrs     x0, sctlr_el1
    ret
    .size   arch_system_control, . - arch_system_control

// arch_translation_control: returns TCR_EL1, the shape of the translation regime (D24.2.193).
//
// Exception level: EL1.
// Reads: TCR_EL1. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_translation_control, "ax"
    .global arch_translation_control
    .type   arch_translation_control, %function
arch_translation_control:
    mrs     x0, tcr_el1
    ret
    .size   arch_translation_control, . - arch_translation_control

// arch_translation_table_base: returns TTBR0_EL1, whose address bits name the level 0 table of the
// lower half (D24.2.208).
//
// Exception level: EL1.
// Reads: TTBR0_EL1. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_translation_table_base, "ax"
    .global arch_translation_table_base
    .type   arch_translation_table_base, %function
arch_translation_table_base:
    mrs     x0, ttbr0_el1
    ret
    .size   arch_translation_table_base, . - arch_translation_table_base

// arch_kernel_translation_table: returns the address of the kernel's level 0 table, the first page of
// the boot tables, which `boot.S` put in TTBR0_EL1 with address space identifier zero.
//
// Exception level: EL1.
// Reads: nothing. Returns: x0, the address. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_kernel_translation_table, "ax"
    .global arch_kernel_translation_table
    .type   arch_kernel_translation_table, %function
arch_kernel_translation_table:
    adrp    x0, __boot_tables_start
    add     x0, x0, :lo12:__boot_tables_start
    ret
    .size   arch_kernel_translation_table, . - arch_kernel_translation_table

// arch_core_identity: returns MPIDR_EL1, which names the core that runs the call (Arm DDI 0487
// M.d, D24.2.128).
//
// Exception level: EL1.
// Reads: MPIDR_EL1. Returns: x0, its value. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_core_identity, "ax"
    .global arch_core_identity
    .type   arch_core_identity, %function
arch_core_identity:
    mrs     x0, mpidr_el1
    ret
    .size   arch_core_identity, . - arch_core_identity

// arch_complete_memory_accesses: waits until every earlier memory access is complete for every
// observer in the Inner Shareable domain, every core included: DSB ISH (Arm DDI 0487 M.d, B2.6.9).
// Before a firmware call that starts a core, so the core finds what the caller wrote for it.
//
// Exception level: EL1.
// Reads: nothing. Clobbers: nothing.
// Stack: none.
    .section .text.arch_complete_memory_accesses, "ax"
    .global arch_complete_memory_accesses
    .type   arch_complete_memory_accesses, %function
arch_complete_memory_accesses:
    dsb     ish
    ret
    .size   arch_complete_memory_accesses, . - arch_complete_memory_accesses

// arch_core_start_address: returns the address of `arch_core_start` (`Boot/boot.S`), where a core
// the firmware starts begins. The image is mapped at itself, so it is the physical address CPU_ON
// takes.
//
// Exception level: EL1.
// Reads: nothing. Returns: x0, the address. Clobbers: x0.
// Stack: none; reads no memory.
    .section .text.arch_core_start_address, "ax"
    .global arch_core_start_address
    .type   arch_core_start_address, %function
arch_core_start_address:
    adrp    x0, arch_core_start
    add     x0, x0, :lo12:arch_core_start
    ret
    .size   arch_core_start_address, . - arch_core_start_address

// arch_synchronize_tables: makes table writes visible to the table walker and to later
// instructions. A write to a table is guaranteed seen by a walk only after a DSB (D8.2.6.1,
// R_SPVBD), and by later instruction fetches only after a context synchronization event (D8.17,
// I_WZCBG). No TLB maintenance: the kernel only ever turns invalid entries valid, and a TLB never
// holds an entry that faults (D8.16, R_XCLRD).
//
// Exception level: EL1.
// Reads: nothing. Clobbers: nothing.
// Stack: none.
    .section .text.arch_synchronize_tables, "ax"
    .global arch_synchronize_tables
    .type   arch_synchronize_tables, %function
arch_synchronize_tables:
    dsb     ish
    isb
    ret
    .size   arch_synchronize_tables, . - arch_synchronize_tables

// arch_set_translation_table_base: makes the CPU walk another lower-half tree from now on: writes
// TTBR0_EL1, whose bits 47:12 name the level 0 table and bits 63:48 the address space identifier
// of the tree's non-global entries (D24.2.208), then an ISB, after which every walk uses the new
// value (a direct write to a System register is seen after a context synchronization event,
// D24.1.2.2).
//
// The kernel's own mappings are entry 0 of every tree it installs, global and the same, so the code
// that switches stays mapped through the switch.
//
// Exception level: EL1, thread context.
// Reads: x0, the new value. Clobbers: nothing.
// Stack: none.
    .section .text.arch_set_translation_table_base, "ax"
    .global arch_set_translation_table_base
    .type   arch_set_translation_table_base, %function
arch_set_translation_table_base:
    msr     ttbr0_el1, x0
    isb
    ret
    .size   arch_set_translation_table_base, . - arch_set_translation_table_base

// arch_forget_address_space: removes every TLB entry of one address space identifier at EL1 and
// EL0, so the identifier can tag another tree: TLBI ASIDE1IS with the identifier in bits 63:48 of
// its operand (C5.5.11). The DSB before it orders the table writes of the ended tree, the DSB after
// it waits for the invalidation to finish, and the ISB makes later instructions see that.
//
// Exception level: EL1, thread context, with TTBR0_EL1 naming another tree.
// Reads: x0, the identifier, 1 to 255. Clobbers: x0.
// Stack: none.
    .section .text.arch_forget_address_space, "ax"
    .global arch_forget_address_space
    .type   arch_forget_address_space, %function
arch_forget_address_space:
    lsl     x0, x0, #48
    dsb     ishst
    tlbi    aside1is, x0
    dsb     ish
    isb
    ret
    .size   arch_forget_address_space, . - arch_forget_address_space

// CTR_EL0.DminLine, bits 19:16: log2 of the words in the smallest data cache line (D24.2.41).
    .equ    CTR_DMINLINE_SHIFT, 16
    .equ    CTR_DMINLINE_MASK, 0xf

// The bytes of a word, in which DminLine counts.
    .equ    WORD_BYTES, 4

// arch_synchronize_instruction_fetch: makes instructions the kernel wrote as data fetchable: cleans
// every data cache line of the range to the point of unification (DC CVAU, C5.3.29), waits for
// that, then invalidates the whole instruction cache to the same point on every core (IC IALLUIS,
// C5.3.40), waits again and synchronizes the context (B2.7.4). Every core: the box may run on
// another than the one that wrote its code, and IC IALLU reaches only the core that runs it, where
// DC CVAU by address reaches every core of the Inner Shareable domain (D7.5.9.12). A box's code is written through the kernel's map of
// its frames and fetched through the box's, so the clean is by the kernel's addresses and the
// invalidation is of everything.
//
// Exception level: EL1, thread context.
// Reads: x0, the first byte; x1, the byte count, which may be zero. Clobbers: x0-x3.
// Stack: none.
    .section .text.arch_synchronize_instruction_fetch, "ax"
    .global arch_synchronize_instruction_fetch
    .type   arch_synchronize_instruction_fetch, %function
arch_synchronize_instruction_fetch:
    mrs     x2, ctr_el0
    ubfx    x2, x2, #CTR_DMINLINE_SHIFT, #4
    mov     x3, #WORD_BYTES
    lsl     x2, x3, x2
    add     x1, x0, x1
    sub     x3, x2, #1
    bic     x0, x0, x3
1:
    cmp     x0, x1
    b.hs    2f
    dc      cvau, x0
    add     x0, x0, x2
    b       1b
2:
    dsb     ish
    ic      ialluis
    dsb     ish
    isb
    ret
    .size   arch_synchronize_instruction_fetch, . - arch_synchronize_instruction_fetch

// arch_selftest_store: stores to arch_selftest_store_target, a word of code, for the boot test of a
// write to read-only memory. arch_selftest_store_access marks the store, whose address the boot
// test expects in ELR.
//
// Exception level: EL1, interrupts masked.
// Reads: nothing. Returns: only if the store succeeds unexpectedly. Clobbers: x0.
// Stack: none.
    .section .text.arch_selftest_store, "ax"
    .global arch_selftest_store
    .type   arch_selftest_store, %function
arch_selftest_store:
    adr     x0, arch_selftest_store_target
    .global arch_selftest_store_access
arch_selftest_store_access:
    str     xzr, [x0]
    ret
    .global arch_selftest_store_target
arch_selftest_store_target:
    .quad   0
    .size   arch_selftest_store, . - arch_selftest_store

// arch_selftest_execute: branches to arch_selftest_data_target, an instruction stored in `.data`,
// for the boot test of executing memory that is not code.
//
// Exception level: EL1, interrupts masked.
// Reads: nothing. Returns: only if the data executes unexpectedly, through the `ret` it holds.
// Clobbers: x0. Stack: none.
    .section .text.arch_selftest_execute, "ax"
    .global arch_selftest_execute
    .type   arch_selftest_execute, %function
arch_selftest_execute:
    adrp    x0, arch_selftest_data_target
    add     x0, x0, :lo12:arch_selftest_data_target
    br      x0
    .size   arch_selftest_execute, . - arch_selftest_execute

// arch_selftest_overflow: moves SP to the boot stack's bottom and pushes, for the boot test of a
// stack overflow. The push lands in the guard page below the stack. arch_selftest_overflow_push
// marks the push, whose address the boot test expects in ELR.
//
// Exception level: EL1, interrupts masked.
// Reads: the linker symbol __stack_bottom. Returns: only if the push succeeds unexpectedly, with SP
// restored. Clobbers: x0, x1.
    .section .text.arch_selftest_overflow, "ax"
    .global arch_selftest_overflow
    .type   arch_selftest_overflow, %function
arch_selftest_overflow:
    mov     x1, sp
    adrp    x0, __stack_bottom
    add     x0, x0, :lo12:__stack_bottom
    mov     sp, x0
    .global arch_selftest_overflow_push
arch_selftest_overflow_push:
    stp     xzr, xzr, [sp, #-16]!
    mov     sp, x1
    ret
    .size   arch_selftest_overflow, . - arch_selftest_overflow

// The instruction arch_selftest_execute branches to: a `ret`, in writable data, which WXN and PXN
// both forbid executing.
    .section .data.arch_selftest_data_target, "aw"
    .balign 4
    .global arch_selftest_data_target
    .type   arch_selftest_data_target, %object
arch_selftest_data_target:
    ret
    .size   arch_selftest_data_target, . - arch_selftest_data_target

// The bounds of the device tree's window, the kernel's image and its parts, the stacks and the boot
// tables as the linker placed them, stored as 64-bit words so Swift can read them as ordinary
// constants.
// `Machine/MemoryMap.swift` is their only reader; `Boot/kernel.ld` defines the symbols they hold.
    .section .rodata.arch_linker_addresses, "a"
    .balign 8

    .global arch_device_tree_start
    .type   arch_device_tree_start, %object
arch_device_tree_start:
    .quad   __device_tree_start
    .size   arch_device_tree_start, . - arch_device_tree_start

    .global arch_efi_header_offset
    .type   arch_efi_header_offset, %object
arch_efi_header_offset:
    .quad   HEADER_OFFSET
    .size   arch_efi_header_offset, . - arch_efi_header_offset

    .global arch_image_slot_size
    .type   arch_image_slot_size, %object
arch_image_slot_size:
    .quad   IMAGE_SLOT_SIZE
    .size   arch_image_slot_size, . - arch_image_slot_size

    .global arch_device_tree_end
    .type   arch_device_tree_end, %object
arch_device_tree_end:
    .quad   __device_tree_end
    .size   arch_device_tree_end, . - arch_device_tree_end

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

    .global arch_code_start
    .type   arch_code_start, %object
arch_code_start:
    .quad   __text_start
    .size   arch_code_start, . - arch_code_start

    .global arch_code_end
    .type   arch_code_end, %object
arch_code_end:
    .quad   __text_end
    .size   arch_code_end, . - arch_code_end

    .global arch_constants_start
    .type   arch_constants_start, %object
arch_constants_start:
    .quad   __rodata_start
    .size   arch_constants_start, . - arch_constants_start

    .global arch_constants_end
    .type   arch_constants_end, %object
arch_constants_end:
    .quad   __rodata_end
    .size   arch_constants_end, . - arch_constants_end

    .global arch_data_start
    .type   arch_data_start, %object
arch_data_start:
    .quad   __data_start
    .size   arch_data_start, . - arch_data_start

    .global arch_data_end
    .type   arch_data_end, %object
arch_data_end:
    .quad   __data_end
    .size   arch_data_end, . - arch_data_end

    .global arch_fault_stacks_start
    .type   arch_fault_stacks_start, %object
arch_fault_stacks_start:
    .quad   __fault_stacks_start
    .size   arch_fault_stacks_start, . - arch_fault_stacks_start

    .global arch_fault_stack_stride
    .type   arch_fault_stack_stride, %object
arch_fault_stack_stride:
    .quad   __fault_stack_stride
    .size   arch_fault_stack_stride, . - arch_fault_stack_stride

    .global arch_fault_stack_size
    .type   arch_fault_stack_size, %object
arch_fault_stack_size:
    .quad   __fault_stack_size
    .size   arch_fault_stack_size, . - arch_fault_stack_size

    .global arch_boot_tables_start
    .type   arch_boot_tables_start, %object
arch_boot_tables_start:
    .quad   __boot_tables_start
    .size   arch_boot_tables_start, . - arch_boot_tables_start

    .global arch_boot_tables_end
    .type   arch_boot_tables_end, %object
arch_boot_tables_end:
    .quad   __boot_tables_end
    .size   arch_boot_tables_end, . - arch_boot_tables_end

// One 64-bit word at each end of the zeroed data. `Boot/kernel.ld` places the first section
// before every other part of `.bss` and the second after it. Nothing writes them, so they read
// zero only if `_start` cleared the whole of `.bss`; `Machine.verifyStartState` checks both. The
// boot test fills them with ones before the CPU starts, so a pass proves the clearing loop ran.
    .section .bss_first_probe, "aw", %nobits
    .balign 8
    .global arch_zeroed_data_first_probe
    .type   arch_zeroed_data_first_probe, %object
arch_zeroed_data_first_probe:
    .skip   8
    .size   arch_zeroed_data_first_probe, . - arch_zeroed_data_first_probe

    .section .bss_last_probe, "aw", %nobits
    .balign 8
    .global arch_zeroed_data_last_probe
    .type   arch_zeroed_data_last_probe, %object
arch_zeroed_data_last_probe:
    .skip   8
    .size   arch_zeroed_data_last_probe, . - arch_zeroed_data_last_probe
