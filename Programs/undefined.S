// A box that runs an instruction that does not exist: `udf`, the permanently undefined encoding,
// its very first instruction. The CPU stops the box with an unknown-reason exception (EC 0) and the
// box ends; the kernel goes on.

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    udf     #0
    .size   _start, . - _start
