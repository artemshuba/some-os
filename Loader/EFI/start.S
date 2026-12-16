// The last instructions under firmware mappings, for QEMU virt with a Cortex-A72 (no FEAT_CCIDX).
// Arm DDI 0487 M.d D7.5, D8, D24.2.31–32 and D24.2.126. No stack accesses in any routine.
.text
.global entry_level
// Firmware EL, no inputs. Return CurrentEL in x0, preserving other registers.
entry_level:
    mrs x0, CurrentEL
    ret

.global exit_stop
// EL1 after an unsuccessful exit. x0 is the reason. x15 identifies the stop, x16 holds its PC.
exit_stop:
    msr daifset, #0xf
    mov x15, #0x534f
    adr x16, 1f
1:  b 1b

.global enter_kernel
// EL1, identity mapped. x0 is the physical entry. Clobbers x1–x12, flags and cache selection.
// Only the boot CPU is active. No firmware or stack reference after this point.
enter_kernel:
    msr daifset, #0xf
    msr cntp_ctl_el0, xzr
    msr cntv_ctl_el0, xzr
    dsb sy
    isb

    // CLIDR_EL1 has seven three-bit cache types. Skip absent and instruction-only caches.
    mrs x1, clidr_el1
    mov x2, #0
.Llevel:
    and x3, x1, #7
    cbz x3, .Ldone
    cmp x3, #2
    b.lo .Lnext
    msr csselr_el1, x2
    isb
    mrs x4, ccsidr_el1

    // CCSIDR_EL1 without CCIDX. Sets and ways are encoded minus one. The way is left-aligned
    // in the low word of the DC CISW operand. The set starts just above the line offset.
    ubfx x5, x4, #3, #10
    clz w6, w5
    and x7, x4, #7
    add x7, x7, #4
    ubfx x8, x4, #13, #15
.Lset:
    mov x9, x5
    lsl x10, x8, x7
    orr x10, x10, x2
.Lway:
    lsl w11, w9, w6
    orr x11, x11, x10
    dc cisw, x11
    subs x9, x9, #1
    b.ge .Lway
    subs x8, x8, #1
    b.ge .Lset
    dsb sy
.Lnext:
    lsr x1, x1, #3
    add x2, x2, #2
    cmp x2, #14
    b.lo .Llevel

    // Discard stale instructions. Clear SCTLR_EL1.M, C and I but preserve the other bits.
.Ldone:
    msr csselr_el1, xzr
    dsb sy
    ic iallu
    dsb sy
    isb
    mrs x12, sctlr_el1
    bic x12, x12, #1
    bic x12, x12, #4
    bic x12, x12, #0x1000
    msr sctlr_el1, x12
    isb
    tlbi vmalle1
    dsb sy
    isb
    br x0

// Compiler memory primitives for the freestanding Swift payload. EL1, firmware stack unused.
// memcpy and memmove take destination x0, source x1, length x2. Return x0, clobber x1–x4, flags.
.global memmove
.global memcpy
memmove:
memcpy:
    cbz x2, .Lreturn
    cmp x0, x1
    b.ls .Lforward
.Lback:
    sub x2, x2, #1
    ldrb w3, [x1, x2]
    strb w3, [x0, x2]
    cbnz x2, .Lback
    ret
.Lforward:
    mov x4, x0
1:  ldrb w3, [x1], #1
    strb w3, [x4], #1
    subs x2, x2, #1
    b.ne 1b
    ret

// memset takes destination x0, byte w1 and count x2. Returns x0, clobbers x2–x3, flags.
.global memset
memset:
    cbz x2, .Lreturn
    mov x3, x0
1:  strb w1, [x3], #1
    subs x2, x2, #1
    b.ne 1b
.Lreturn:
    ret
