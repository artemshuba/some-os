// A box that runs its own data: it copies four instructions to its stack and branches to them.
//
// A box's stack is EL0 read-write and never executable (MemoryUse.boxData, UXN), so the fetch
// faults at the first copied instruction, 16 bytes below the stack's top, and the box ends. Should
// the copy run, it exits with BROKEN: the copied instructions use no address of their own.

#include "Trap.h"

// The status of a fetch that should have faulted.
    .equ    BROKEN, 1

// The bytes of the copy, four instructions, which also keeps the stack pointer aligned.
    .equ    PAYLOAD_SIZE, 16

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    adr     x9, payload
    ldp     x10, x11, [x9]
    sub     sp, sp, #PAYLOAD_SIZE
    stp     x10, x11, [sp]
    mov     x12, sp
    br      x12

// What the stack would run.
payload:
    mov     x0, #BROKEN
    mov     x8, #TRAP_CALL_EXIT
    svc     #0
    brk     #0
    .size   _start, . - _start
