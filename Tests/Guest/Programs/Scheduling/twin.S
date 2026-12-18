// One of two boxes that run at once, at the same addresses, each in its own address space.
//
// It keeps the word it starts with in x0, which its parent gives each twin differently, at the top
// of its stack: the same virtual address in both boxes. Then, for three rounds, it spins long
// enough for the timer to take the CPU from it, so the other twin runs between, checks that the
// word is still its own, and writes a line. It exits with 0, or with BROKEN when the word changed:
// that would mean the two boxes shared a page, or a TLB entry.

#include "Trap.h"

    .equ    CONSOLE_HANDLE, 1
    .equ    BROKEN, 1

// How many rounds, and how many turns of the spin loop each takes: some tens of milliseconds
// under QEMU, several ticks of 10 ms.
    .equ    ROUND_COUNT, 3
    .equ    SPIN_COUNT, 0x2000000

// The frame that holds the word, which keeps the stack pointer aligned.
    .equ    FRAME_SIZE, 16

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    mov     x19, x0
    str     x19, [sp, #-FRAME_SIZE]!
    adr     x20, rounds
    mov     x21, #ROUND_COUNT

round:
    mov     x9, #SPIN_COUNT
spin:
    subs    x9, x9, #1
    b.ne    spin

    ldr     x10, [sp]
    cmp     x10, x19
    b.ne    broken

    mov     x0, #CONSOLE_HANDLE
    mov     x1, x20
    mov     x2, #(round_line_end - rounds)
    mov     x8, #TRAP_CALL_WRITE
    svc     #0
    cmp     x0, #(round_line_end - rounds)
    b.ne    broken

    add     x20, x20, #(round_line_end - rounds)
    subs    x21, x21, #1
    b.ne    round

    mov     x0, #0
    b       exit

broken:
    mov     x0, #BROKEN

exit:
    mov     x8, #TRAP_CALL_EXIT
    svc     #0
    brk     #0
    .size   _start, . - _start

// One line per round, all the same length, so round n's starts n - 1 lengths in.
rounds:
    .ascii  "round 1, my word still mine\n"
round_line_end:
    .ascii  "round 2, my word still mine\n"
    .ascii  "round 3, my word still mine\n"
