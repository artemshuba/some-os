// A box that writes to the kernel: it stores to the address it starts with in x0, which its parent
// gives as the kernel's first page (BundledProgram.argument).
//
// The kernel's pages are in every box's tables, but only for EL1 (AP[1] clear), so the store
// faults and the box ends; the kernel goes on. Should the store ever succeed, the box exits with
// BROKEN, which its parent reports and the boot test refuses.

#include "Trap.h"

// The status of a store that should have faulted.
    .equ    BROKEN, 1

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    str     xzr, [x0]

    mov     x0, #BROKEN
    mov     x8, #TRAP_CALL_EXIT
    svc     #0
    brk     #0
    .size   _start, . - _start
