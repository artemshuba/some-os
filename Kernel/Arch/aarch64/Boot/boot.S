// The kernel's entry point: the first instruction the CPU runs after the platform's loader starts
// the image.
//
// `_start` establishes what Swift code assumes already holds (interrupts masked, floating point
// usable, a stack, zeroed globals, exception vectors, translation and caches on) and calls
// `kernelMain` in `Core` as early as it can. No Swift code runs with translation off.
//
// `arch_core_start`, at the end, is where every other core begins, when the boot core has asked
// the firmware to start it (`Machine+Cores.swift`). It repeats the steps of `_start` that set up a
// core, through the same macros, and enters the thread the boot core prepared for it. Its code is the same on every AArch64 board. What it relies on from the loader (AArch64
// state at EL1, the MMU off, the PC at the ELF entry point, the image at its link address, nothing
// in the general-purpose registers, and a data cache that holds nothing that differs from memory) is
// the platform's guarantee, listed in the doc comment of `Kernel/Platforms/QEMUVirt/Platform.swift`.
//
// The tables it builds map the image at its own addresses, in the lower half (`TTBR0_EL1`); the
// upper half is closed. `Support/Translation/TranslationDescriptor.swift` holds the same descriptor
// bits, and `Machine.verifyStartState` walks these tables with it on every boot, so the two cannot
// disagree silently.

#include "CPUState.h"

// CPACR_EL1.FPEN, bits 21:20: 0b11 traps no floating-point or SIMD instruction at EL1 or EL0
// (Arm DDI 0487 M.d, D24.2.35). Every other CPACR_EL1 bit is left zero.
    .equ    CPACR_EL1_FPEN_SHIFT, 20
    .equ    CPACR_EL1_FPEN_NO_TRAP, 0x3
    .equ    CPACR_EL1_FP_ENABLED, CPACR_EL1_FPEN_NO_TRAP << CPACR_EL1_FPEN_SHIFT

// The width of one store while zeroing `.bss` and the boot tables. The linker script aligns the
// bounds to 16 bytes or to pages, so whole 8-byte words cover them exactly and no store is
// unaligned.
    .equ    BSS_STORE_BYTES, 8

// The 4 KiB translation granule: a page, and the size of every table (Arm DDI 0487 M.d, D8.2.8).
    .equ    PAGE_SHIFT, 12
    .equ    PAGE_SIZE, 1 << PAGE_SHIFT

// Each level's index is 9 bits of the address: level 0 takes bits 47:39, level 1 38:30, level 2
// 29:21 and level 3 20:12 (D8.2, Table D8-16). A level 2 entry covers 2 MiB.
    .equ    INDEX_BITS, 9
    .equ    LEVEL0_SHIFT, 39
    .equ    LEVEL1_SHIFT, 30
    .equ    LEVEL2_SHIFT, 21
    .equ    LEVEL3_SHIFT, 12

// Descriptor bits (D8.3, Table D8-48; D8.3.1.2, Table D8-52). Must equal the constants of
// `TranslationDescriptor.swift`; its host tests pin the same values.
    .equ    DESCRIPTOR_VALID, 1 << 0          // bit 0: valid
    .equ    DESCRIPTOR_TABLE_OR_PAGE, 1 << 1  // bit 1: a table link at levels 0-2, a page at level 3
    .equ    DESCRIPTOR_READ_ONLY, 1 << 7      // AP[2]: read-only at EL1
    .equ    DESCRIPTOR_INNER_SHAREABLE, 3 << 8  // SH: Inner Shareable
    .equ    DESCRIPTOR_ACCESSED, 1 << 10      // AF: set, so first use does not fault
    .equ    DESCRIPTOR_PRIVILEGED_EXECUTE_NEVER, 1 << 53    // PXN
    .equ    DESCRIPTOR_UNPRIVILEGED_EXECUTE_NEVER, 1 << 54  // UXN
// AttrIndx, bits 4:2, is 0 for every mapping here: entry 0 of MAIR_EL1, Normal Write-Back memory.

    .equ    NORMAL_MEMORY, DESCRIPTOR_VALID | DESCRIPTOR_INNER_SHAREABLE | DESCRIPTOR_ACCESSED | DESCRIPTOR_UNPRIVILEGED_EXECUTE_NEVER
    .equ    TABLE_LINK, DESCRIPTOR_VALID | DESCRIPTOR_TABLE_OR_PAGE
    .equ    CODE_PAGE, NORMAL_MEMORY | DESCRIPTOR_TABLE_OR_PAGE | DESCRIPTOR_READ_ONLY
    .equ    CONSTANTS_PAGE, NORMAL_MEMORY | DESCRIPTOR_TABLE_OR_PAGE | DESCRIPTOR_READ_ONLY | DESCRIPTOR_PRIVILEGED_EXECUTE_NEVER
    .equ    DATA_PAGE, NORMAL_MEMORY | DESCRIPTOR_TABLE_OR_PAGE | DESCRIPTOR_PRIVILEGED_EXECUTE_NEVER
    .equ    CONSTANTS_BLOCK, NORMAL_MEMORY | DESCRIPTOR_READ_ONLY | DESCRIPTOR_PRIVILEGED_EXECUTE_NEVER

// MAIR_EL1 (D24.2.126): attribute 0 is 0xff, Normal memory, Inner and Outer Write-Back
// Non-transient, read- and write-allocate; attribute 1 is 0x04, Device-nGnRE.
    .equ    MAIR_NORMAL_WRITE_BACK, 0xff
    .equ    MAIR_DEVICE_NGNRE, 0x04
    .equ    MAIR_VALUE, MAIR_NORMAL_WRITE_BACK | (MAIR_DEVICE_NGNRE << 8)

// TCR_EL1 (D24.2.193), written whole, without IPS, which is added from the CPU's PARange. T0SZ and
// T1SZ = 16: 48-bit addresses, walks from level 0 (D8.2.8, Table D8-18). TG0 = 0b00, 4 KiB.
// IRGN0 = ORGN0 = 0b01 and SH0 = 0b11: table walks use Write-Back, Inner Shareable memory. EPD1 = 1:
// no walk for the upper half, so every access there faults at level 0. TG1 = 0b10 keeps the unused
// half's granule field legal. Everything else 0: no top-byte-ignore, no hardware Access flag,
// 8-bit ASIDs.
    .equ    TCR_ADDRESS_SIZE, 64 - 48
    .equ    TCR_T0SZ, TCR_ADDRESS_SIZE << 0
    .equ    TCR_IRGN0_WRITE_BACK, 1 << 8
    .equ    TCR_ORGN0_WRITE_BACK, 1 << 10
    .equ    TCR_SH0_INNER, 3 << 12
    .equ    TCR_T1SZ, TCR_ADDRESS_SIZE << 16
    .equ    TCR_EPD1, 1 << 23
    .equ    TCR_TG1_4K, 2 << 30
    .equ    TCR_VALUE, TCR_T0SZ | TCR_IRGN0_WRITE_BACK | TCR_ORGN0_WRITE_BACK | TCR_SH0_INNER | TCR_T1SZ | TCR_EPD1 | TCR_TG1_4K

// TCR_EL1.IPS, bits 34:32, the output address size: the smaller of ID_AA64MMFR0_EL1.PARange (bits
// 3:0) and 0b101, 48 bits. The two fields share encodings up to 48 bits (D24.2.193, D24.2.87), and
// these descriptors cannot express more.
    .equ    TCR_IPS_SHIFT, 32
    .equ    PARANGE_MASK, 0xf
    .equ    IPS_48_BITS, 0x5

// ID_AA64MMFR0_EL1.TGran4, bits 31:28 (D24.2.87): 0b0000 is the 4 KiB granule, 0b0001 the same
// with 52-bit addresses; 0b1111 is not supported and the rest is reserved.
    .equ    TGRAN4_SHIFT, 28
    .equ    TGRAN4_WIDTH, 4
    .equ    TGRAN4_LAST_SUPPORTED, 0x1

// SCTLR_EL1 (D24.2.174), written whole because nearly every field resets to an UNKNOWN value:
// M (0), C (2) and I (12) turn translation and both caches on; SA (3) checks SP alignment at EL1;
// WXN (19) makes writable memory never executable whatever PXN says (D8.4.1.2.4). The rest are
// RES1 when their feature is absent and, when it is present, 1 keeps the behaviour the kernel
// assumes: EOS (11) and EIS (22) exception return and entry synchronize context, SPAN (23) leaves
// PSTATE.PAN alone, and TSCXT (20), nTLSMD (28), LSMAOE (29), ITD (7) and SED (8) concern EL0 or
// AArch32 only. Every newer feature's enable stays 0.
    .equ    SCTLR_M, 1 << 0
    .equ    SCTLR_C, 1 << 2
    .equ    SCTLR_SA, 1 << 3
    .equ    SCTLR_ITD, 1 << 7
    .equ    SCTLR_SED, 1 << 8
    .equ    SCTLR_EOS, 1 << 11
    .equ    SCTLR_I, 1 << 12
    .equ    SCTLR_WXN, 1 << 19
    .equ    SCTLR_TSCXT, 1 << 20
    .equ    SCTLR_EIS, 1 << 22
    .equ    SCTLR_SPAN, 1 << 23
    .equ    SCTLR_NTLSMD, 1 << 28
    .equ    SCTLR_LSMAOE, 1 << 29
    .equ    SCTLR_KEPT_ONES, SCTLR_ITD | SCTLR_SED | SCTLR_EOS | SCTLR_TSCXT | SCTLR_EIS | SCTLR_SPAN | SCTLR_NTLSMD | SCTLR_LSMAOE
    .equ    SCTLR_VALUE, SCTLR_KEPT_ONES | SCTLR_M | SCTLR_C | SCTLR_SA | SCTLR_I | SCTLR_WXN

// map_run: writes level 3 page descriptors for every page of [x0, x1), each at its own address,
// into consecutive level 3 tables at x13. The image-relative page number indexes them as one
// array, so it does not wrap at a level 2 boundary.
//
// Reads: x0 and x1, page-aligned, x9, the image base, and x13, the first leaf table.
// Clobbers: x0-x4.
    .macro  map_run descriptor
    ldr     x2, =\descriptor
1:  cmp     x0, x1
    b.hs    2f
    sub     x3, x0, x9
    lsr     x3, x3, #LEVEL3_SHIFT
    orr     x4, x0, x2
    str     x4, [x13, x3, lsl #3]
    add     x0, x0, #PAGE_SIZE
    b       1b
2:
    .endm

// map_pages: map_run over [start, end), two linker symbols.
//
// Reads: x9 and x13, as map_run. Clobbers: x0-x4.
    .macro  map_pages start, end, descriptor
    adrp    x0, \start
    add     x0, x0, :lo12:\start
    adrp    x1, \end
    add     x1, x1, :lo12:\end
    map_run \descriptor
    .endm

// prepare_core: steps 1 and 2 of `_start`, which every core takes first.
//
// Step 1: mask every interrupt class. The CPU resets with them masked; a loader might not leave
// them so, and nothing can take an interrupt until the vector table exists.
//
// Step 2: stop floating-point and SIMD instructions from trapping. CPACR_EL1.FPEN resets to an
// UNKNOWN value (Arm DDI 0487 M.d, D24.2.35), and QEMU resets it to zero, which traps them
// (QEMU 11.1.4 target/arm/helper.c, cpacr_reset writes 0). Compiled Swift uses SIMD registers in
// ordinary code (a `ldr q0` within the first few instructions of `kernelMain`). The ISB makes the
// new value apply to the next instruction.
//
// Clobbers: x0.
    .macro  prepare_core
    msr     daifset, #DAIF_ALL_MASKED
    mov     x0, #CPACR_EL1_FP_ENABLED
    msr     cpacr_el1, x0
    isb
    .endm

// install_vectors: step 6 of `_start`. VBAR_EL1 holds the vector table's base for every exception
// taken to EL1 (Arm DDI 0487 M.d, D24.2.213); the ISB makes the new value apply to the next
// instruction.
//
// Clobbers: x0.
    .macro  install_vectors
    adrp    x0, arch_vectors
    add     x0, x0, :lo12:arch_vectors
    msr     vbar_el1, x0
    isb
    .endm

// check_granule: step 7 of `_start`. Without the 4 KiB granule the kernel's tables mean nothing,
// so the core stops with translation untouched. There is no message: the console's driver is
// Swift.
//
// Clobbers: x0.
    .macro  check_granule
    mrs     x0, id_aa64mmfr0_el1
    ubfx    x0, x0, #TGRAN4_SHIFT, #TGRAN4_WIDTH
    cmp     x0, #TGRAN4_LAST_SUPPORTED
    // arch_halt can lie beyond the 1 MiB reach of a conditional branch.
    b.ls    1f
    b       arch_halt
1:
    .endm

// turn_translation_on: steps 9 to 11 of `_start`, with the kernel's level 0 table in \table.
//
// Step 9: program the translation regime. Each register is written whole: their fields reset to
// UNKNOWN values. The ISB makes them apply before translation is turned on (D24.1.2.2).
//
// Step 10: invalidate what may be stale. A TLB's content after reset is IMPLEMENTATION DEFINED
// (D8.16.1, R_BQCDZ), and the instruction cache can hold instructions even while caching is off
// (D7.5.7), so both are emptied before they are used. The data cache is the loader's duty (D7.5.6;
// see the header), and for a core the firmware starts, the firmware's: its caches are clean and
// coherent with memory (DEN 0022F.b, 6.4.3.4).
//
// Step 11: turn translation and both caches on. The next instruction is fetched through the
// tables, at the same address, because the image is mapped at itself.
//
// Clobbers: x0-x2.
    .macro  turn_translation_on table
    ldr     x0, =MAIR_VALUE
    msr     mair_el1, x0
    mrs     x1, id_aa64mmfr0_el1
    and     x1, x1, #PARANGE_MASK
    mov     x2, #IPS_48_BITS
    cmp     x1, x2
    csel    x1, x1, x2, ls
    ldr     x0, =TCR_VALUE
    orr     x0, x0, x1, lsl #TCR_IPS_SHIFT
    msr     tcr_el1, x0
    msr     ttbr0_el1, \table
    isb

    tlbi    vmalle1
    ic      iallu
    dsb     nsh
    isb

    ldr     x0, =SCTLR_VALUE
    msr     sctlr_el1, x0
    isb
    .endm

    .section .text.boot, "ax"
    .global _start
    .type   _start, %function

// _start: the ELF entry point.
//
// Exception level: EL1, as the platform's loader starts the image. Checked later, in Swift, by
//   `Machine.verifyStartState`.
// Reads: ID_AA64MMFR0_EL1; the linker symbols of the image's bounds, the stacks, the zeroed data,
//   the boot tables and the device tree's window, and the vector table's address, arch_vectors.
// Clobbers: x0-x13, x29, x30, SP, DAIF, CPACR_EL1, SPSel, VBAR_EL1, MAIR_EL1, TCR_EL1,
//   TTBR0_EL1, SCTLR_EL1, the TLB and the instruction cache.
// Stack: none on entry; installs the boot stack in step 3.
// Never returns.
_start:
    // Steps 1 and 2: mask interrupts and let floating point run (see the macro).
    prepare_core

    // Step 3: install the boot stack. SP becomes SP_EL1, pointing at the stack's top; the
    // stack grows down from there.
    msr     spsel, #SPSEL_KERNEL
    adrp    x0, __stack_top
    add     x0, x0, :lo12:__stack_top
    mov     sp, x0

    // Step 4: zero `.bss` and, after it, the boot tables. Swift's globals start out zero only if
    // this runs, and a table entry of zero is invalid (D8.3, R_KHVQT), so the pool starts as
    // tables that map nothing.
    adrp    x0, __bss_start
    add     x0, x0, :lo12:__bss_start
    adrp    x1, __boot_tables_end
    add     x1, x1, :lo12:__boot_tables_end
1:  cmp     x0, x1
    b.hs    2f
    str     xzr, [x0], #BSS_STORE_BYTES
    b       1b

    // Step 5: give the boot thread its thread-local block, which step 4 has just zeroed, before
    // anything can read one: the fault path asks it whether a domain's own code was running, and
    // Swift's concurrency runtime keeps its per-thread words in it. TPIDR_EL1 is the thread pointer
    // of code at EL1 (Arm DDI 0487 M.d, D24.2.192); `-mtp=el1` compiles the runtime to read it, and
    // every thread switch sets it (`Threads/context.S`).
2:  adrp    x0, __boot_thread_block
    add     x0, x0, :lo12:__boot_thread_block
    msr     tpidr_el1, x0

    // Step 6: install the exception vectors, so a fault or a Swift trap from here on is reported.
    // Not earlier: the fault path keeps its flags in `.bss`, which step 4 has just cleared.
    install_vectors

    // Step 7: check the granule (see the macro).
    check_granule

    // Step 8: three shared levels followed by one leaf per occupied span (D8.3.1.1).
    adrp    x10, __boot_tables_start
    add     x10, x10, :lo12:__boot_tables_start
    add     x11, x10, #PAGE_SIZE
    add     x12, x11, #PAGE_SIZE
    add     x13, x12, #PAGE_SIZE

    adrp    x2, __kernel_start
    add     x2, x2, :lo12:__kernel_start
    ubfx    x3, x2, #LEVEL0_SHIFT, #INDEX_BITS
    orr     x4, x11, #TABLE_LINK
    str     x4, [x10, x3, lsl #3]
    ubfx    x3, x2, #LEVEL1_SHIFT, #INDEX_BITS
    orr     x4, x12, #TABLE_LINK
    str     x4, [x11, x3, lsl #3]
    // kernel.ld bounds this loop to the level 2 table and reserves STUB_TABLE_COUNT pages.
    mov     x9, x2
    mov     x5, x13
    adrp    x6, __kernel_end
    add     x6, x6, :lo12:__kernel_end
.Limage_leaf:
    ubfx    x3, x2, #LEVEL2_SHIFT, #INDEX_BITS
    orr     x4, x5, #TABLE_LINK
    str     x4, [x12, x3, lsl #3]
    add     x5, x5, #PAGE_SIZE
    add     x2, x2, #(1 << LEVEL2_SHIFT)
    cmp     x2, x6
    b.lo    .Limage_leaf

    // The device tree's window is one 2 MiB block of constants beside the image, under the same
    // level 2 table: `kernel.ld` asserts both lie in one 1 GiB and are 2 MiB aligned.
    adrp    x5, __device_tree_start
    add     x5, x5, :lo12:__device_tree_start
    ubfx    x3, x5, #LEVEL2_SHIFT, #INDEX_BITS
    ldr     x6, =CONSTANTS_BLOCK
    orr     x4, x5, x6
    str     x4, [x12, x3, lsl #3]

    // The image is four runs of pages and a fault stack for each core, each mapped as what it is.
    // The page below each stack is never written: it stays invalid, the guard an overflow faults
    // on.
    map_pages __text_start, __text_end, CODE_PAGE
    map_pages __rodata_start, __rodata_end, CONSTANTS_PAGE
    map_pages __data_start, __data_end, DATA_PAGE
    map_pages __stack_bottom, __stack_top, DATA_PAGE

    // Each fault stack ends a stride above the last one's end, and starts its size below its end.
    adrp    x5, __fault_stacks_start
    add     x5, x5, :lo12:__fault_stacks_start
    adrp    x6, __fault_stacks_end
    add     x6, x6, :lo12:__fault_stacks_end
    ldr     x7, =__fault_stack_stride
    ldr     x8, =__fault_stack_size
3:  cmp     x5, x6
    b.hs    4f
    add     x5, x5, x7
    sub     x0, x5, x8
    mov     x1, x5
    map_run DATA_PAGE
    b       3b
4:

    // Steps 9 to 11: translation and caches on, through the tables just built (see the macro).
    turn_translation_on x10

    // Step 12: enter Swift. A zero frame pointer and link register end a debugger's backtrace
    // here (Arm AAPCS64, release 2026Q3, "The Frame Pointer": address zero ends the frame chain).
    // `kernelMain` never returns; if it did, the CPU stops for good.
    mov     x29, xzr
    mov     x30, xzr
    bl      kernelMain
    b       arch_halt

    .ltorg
    .size   _start, . - _start

// arch_core_start: where a core other than the boot core begins, at the entry point the boot core
// gave PSCI's CPU_ON (`Machine+Cores.swift`).
//
// The firmware starts the core at EL1 with the MMU and the caches off, interrupts masked, and the
// CPU_ON call's context identifier in x0 (DEN 0022F.b, 6.4.3.3, 6.4.3.4 and 6.4.3.7). That identifier is the
// context word of the core's first thread, which the boot core made with `arch_make_context`, on a
// stack of the kernel heap's, and wrote with its caches on. This routine reads none of it before its
// own caches are on, so no cache maintenance is needed on either side: once they are, the core is
// coherent with the boot core (D7.5.6). It runs the steps of `_start` that set up a core, on the
// kernel's own tables, the first page of the boot tables with address space identifier zero (not
// whatever the boot core's TTBR0_EL1 holds, which a box may have changed), and then enters the
// thread. The globals are already cleared and the tables built.
//
// Exception level: EL1, translation off.
// Reads: x0, the context word's address; ID_AA64MMFR0_EL1; the vector table's and the boot
//   tables' addresses.
// Clobbers: x0-x2, x10, x20, SP, DAIF, CPACR_EL1, SPSel, VBAR_EL1, MAIR_EL1, TCR_EL1, TTBR0_EL1,
//   SCTLR_EL1, the TLB and the instruction cache.
// Stack: none; the thread's, from `arch_enter_context` on.
// Never returns.
    .section .text.arch_core_start, "ax"
    .global arch_core_start
    .type   arch_core_start, %function
arch_core_start:
    mov     x20, x0
    prepare_core
    msr     spsel, #SPSEL_KERNEL
    install_vectors
    check_granule
    adrp    x10, __boot_tables_start
    add     x10, x10, :lo12:__boot_tables_start
    turn_translation_on x10

    // Into the thread: its stack, its thread-local block and its entry, from its switch frame.
    mov     x0, x20
    b       arch_enter_context

    .ltorg
    .size   arch_core_start, . - arch_core_start

// The number of boot table pages `_start` filled. `Memory/BootTablePool.swift` hands out the pool's
// pages after these.
    .section .rodata.arch_boot_tables_used_by_stub, "a"
    .balign 8
    .global arch_boot_tables_used_by_stub
    .type   arch_boot_tables_used_by_stub, %object
arch_boot_tables_used_by_stub:
    .quad   STUB_TABLE_COUNT
    .size   arch_boot_tables_used_by_stub, . - arch_boot_tables_used_by_stub

#ifdef EFI_KERNEL
    /* Handoff v2. Keep this note distinct from the direct kernel, even at the same entry. */
    .section .note.someOS,"a",%note
    .balign 4
    .global arch_efi_contract
arch_efi_contract:
    .long 7, 12, 1
    .asciz "someOS"
    .balign 4
    .long 2, HEADER_OFFSET, IMAGE_SLOT_SIZE
#endif
