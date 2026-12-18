// A box that never makes a call and never stops: it branches to itself.
//
// Only the timer takes the CPU from it. Its parent sleeps a few ticks and then stops it, which
// works only if the box gave way at every tick: the box is preempted though the kernel is not.

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    b       _start
    .size   _start, . - _start
