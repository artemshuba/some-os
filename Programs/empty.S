// The least a box can do: exit with 0 at once. The boot runs hundreds of it, one after another,
// to show that each box gives back everything it took.

#include "Trap.h"

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    mov     x0, #0
    mov     x8, #TRAP_CALL_EXIT
    svc     #0
    brk     #0
    .size   _start, . - _start
