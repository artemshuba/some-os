// An independent EL1 recipient. No stack, Swift runtime, firmware calls or input registers.
// Observe the loader's machine state before touching anything. All registers are scratch.
.section .note.someOS,"",%note
.balign 4
    .long 7, 12, 1
    .asciz "someOS"
    .balign 4
    .long 2, HEADER_OFFSET, IMAGE_SLOT_SIZE

.data
.global pattern
pattern: .quad 0x123456789abcdef0
.bss
.global zeroes
zeroes: .space 4096

.text
.global _start
_start:
    // The executing PC must equal the ELF entry. DDI 0487 M.d, CurrentEL, DAIF, SCTLR_EL1.
    adr x1, _start
    ldr x2, =KERNEL_BASE
    cmp x1, x2
    b.ne .Lstate
    mrs x1, CurrentEL
    cmp x1, #4
    b.ne .Lstate
    mrs x1, daif
    and x1, x1, #0x3c0
    cmp x1, #0x3c0
    b.ne .Lstate
    mrs x1, sctlr_el1
    mov x2, #0x1005
    tst x1, x2
    b.ne .Lstate
    adr x0, state_ok
    bl print

    // No PT_LOAD covers the gap up to the data page. Code can end on any byte.
    ldr x1, =CODE_END
    adr x2, pattern
.Lgap:
    cmp x1, x2
    b.hs .Ldata
    ldrb w3, [x1], #1
    cbnz w3, .Limage
    b .Lgap

    // The data word is followed by the shared-page gap, BSS and the unused slot tail.
.Ldata:
    adr x1, pattern
    ldr x2, [x1], #8
    ldr x3, =0x123456789abcdef0
    cmp x2, x3
    b.ne .Limage
    ldr x2, =SLOT_END
1:  ldr x3, [x1], #8
    cbnz x3, .Limage
    cmp x1, x2
    b.lo 1b
    adr x0, image_ok
    bl print

    // Check the v2 header, the FDT's big-endian magic and length and the descriptor stride.
    ldr x1, =HEADER_BASE
    ldr x2, [x1]
    ldr x3, =0x544f4f42454d4f53
    cmp x2, x3
    b.ne .Lheader
    ldr w2, [x1, #8]
    cmp w2, #2
    b.ne .Lheader
    ldr w2, [x1, #12]
    cmp w2, #4096
    b.ne .Lheader
    ldr x3, =DEVICE_TREE_BASE
    ldr w4, [x3]
    rev w4, w4
    ldr w5, =0xd00dfeed
    cmp w4, w5
    b.ne .Lheader
    ldr w4, [x3, #4]
    rev w4, w4
    ldr w5, [x1, #16]
    cmp w4, w5
    b.ne .Lheader
    ldr w6, =HEADER_OFFSET
    cmp w4, w6
    b.hi .Lheader
    ldr w2, [x1, #20]
    cmp w2, #1
    b.ne .Lheader
    ldp w2, w3, [x1, #24]
    cmp w2, #40
    b.lo .Lheader
    tst w2, #7
    b.ne .Lheader
    cbz w3, .Lheader
    ldr w4, =MAP_CAPACITY
    cmp w3, w4
    b.hi .Lheader
    udiv w4, w3, w2
    msub w4, w4, w2, w3
    cbnz w4, .Lheader

    // The boot device's transport must be a virtio-mmio slot with a block device in it: the magic
    // "virt" at 0 and the device ID 2 at 8 (virtio 1.3, 4.2.2 and 5).
    ldr x4, [x1, #32]
    cbz x4, .Lheader
    ldr w5, [x4]
    ldr w6, =0x74726976
    cmp w5, w6
    b.ne .Lheader
    ldr w5, [x4, #8]
    cmp w5, #2
    b.ne .Lheader

    // The v2 fields end at byte 40. The rest of the header page must be zero.
    add x4, x1, #40
    add x1, x1, #4096
.Lreserved:
    ldr x5, [x4], #8
    cbnz x5, .Lheader
    cmp x4, x1
    b.lo .Lreserved

    // Every reserved page must still be EfiLoaderData in the final map, in any descriptor order.
    add x3, x1, x3
    ldr x4, =DEVICE_TREE_BASE
    ldr x5, =SLOT_END
.Lpage:
    mov x6, x1
.Lsearch:
    cmp x6, x3
    b.hs .Lheader
    ldr w7, [x6]
    ldr x8, [x6, #8]
    ldr x9, [x6, #24]
    add x6, x6, x2
    cmp w7, #2
    b.ne .Lsearch
    subs x8, x4, x8
    b.lo .Lsearch
    cmp x9, x8, lsr #12
    b.ls .Lsearch
    add x4, x4, #4096
    cmp x4, x5
    b.lo .Lpage
    adr x0, passed
    b .Lfinish
.Lstate:
    adr x0, bad_state
    b .Lfinish
.Limage:
    adr x0, bad_image
    b .Lfinish
.Lheader:
    adr x0, bad_header
.Lfinish:
    bl print
    // PSCI SYSTEM_OFF, DEN 0022 F.b §5.1.9, HVC as on the virt board.
    ldr w0, =0x84000008
    hvc #0
1:  wfi
    b 1b

// EL1, no stack. Print the NUL-terminated string at x0. Clobbers x0–x3.
// QEMU virt's early PL011 (Platform.swift), UARTFR.TXFF and UARTDR (DDI 0183G Table 3-1).
.equ PL011, BOARD_UART
.equ UARTFR, 0x18
.equ TXFF, 5
print:
    mov x1, #PL011
1:  ldrb w2, [x0], #1
    cbz w2, 3f
2:  ldr w3, [x1, #UARTFR]
    tbnz w3, #TXFF, 2b
    str w2, [x1]
    b 1b
3:  ret
state_ok: .asciz "fixture: entry EL1, DAIF masked, MMU and caches off\r\n"
image_ok: .asciz "fixture: shared page and zero fill verified\r\n"
passed: .ascii "fixture: FDT and EFI map verified\r\n"
        .ascii SYSTEM_NAME
        .asciz ": UEFI HANDOFF PASS\r\n"
bad_state: .asciz "fixture: bad entry\r\n"
bad_image: .asciz "fixture: bad image\r\n"
bad_header: .asciz "fixture: bad handoff\r\n"
