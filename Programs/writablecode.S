// A program whose code is writable: its one section asks for write and execute both, so the linker
// makes a segment that is both. The loader refuses it before a page is mapped, and the box never
// starts. Should it start, it exits with BROKEN.

#include "Trap.h"

    .equ    BROKEN, 1

    .section .text.start, "awx"
    .global _start
    .type   _start, %function
_start:
    mov     x0, #BROKEN
    mov     x8, #TRAP_CALL_EXIT
    svc     #0
    brk     #0
    .size   _start, . - _start
