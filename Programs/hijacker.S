// A box that runs the kernel's code: it branches to the address it starts with in x0, which its
// parent gives as the kernel's first page (BundledProgram.argument).
//
// The kernel's pages are never executable at EL0 (UXN), so the fetch faults and the box ends.
// Without UXN the box would run the kernel's entry stub at EL0, which faults later and elsewhere:
// the boot test requires the fault at this exact address.

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    br      x0
    .size   _start, . - _start
