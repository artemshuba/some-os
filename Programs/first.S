// The first program in a box: writes one line to the console it was handed, then exits with 0.
//
// It uses only the trap interface (Kernel/Support/Box/TrapCall.swift): `svc #0`, the call's number
// in x8, its arguments in x0 to x2, the result in x0. It also checks what it relies on: a frame on
// its stack, which must be mapped writable at EL0, and the registers a call must leave as they were,
// all but x0. When a check fails it exits with BROKEN instead, which the boot test refuses.

// The call numbers of the trap interface.
    .equ    CALL_WRITE, 1
    .equ    CALL_EXIT, 2

// The handle the boot hands this program its console under.
    .equ    CONSOLE_HANDLE, 1

// A value kept in a callee-saved register across the call, small enough for a compare immediate,
// and the status of a failed check.
    .equ    SENTINEL, 0xabc
    .equ    BROKEN, 1

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    stp     x29, x30, [sp, #-16]!
    mov     x19, #SENTINEL

    mov     x0, #CONSOLE_HANDLE
    adr     x1, message
    mov     x2, #(message_end - message)
    mov     x8, #CALL_WRITE
    svc     #0

    // The call wrote every byte, and changed no register but x0.
    cmp     x0, #(message_end - message)
    b.ne    broken
    adr     x9, message
    cmp     x1, x9
    b.ne    broken
    cmp     x2, #(message_end - message)
    b.ne    broken
    cmp     x8, #CALL_WRITE
    b.ne    broken
    cmp     x19, #SENTINEL
    b.ne    broken

    ldp     x29, x30, [sp], #16
    mov     x0, #0
    b       exit

broken:
    mov     x0, #BROKEN

exit:
    mov     x8, #CALL_EXIT
    svc     #0

    // `exit` does not return; if it did, this stops the box with a fault its parent reports.
    brk     #0
    .size   _start, . - _start

message:
    .ascii  "hello from EL0\n"
message_end:
