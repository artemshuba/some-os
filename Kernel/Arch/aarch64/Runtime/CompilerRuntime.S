// The C library functions the compiler calls on its own, and nothing else.
//
// Embedded Swift has no C library underneath it, yet LLVM inserts calls to memset and memcpy for
// zeroing, filling and copying memory (Embedded Swift documentation, "Managing external
// dependencies"). memmove is not listed there; it is LLVM's form of the copy for storage that may
// overlap, provided so such a copy links. This file is the one place the three are defined.
//
// Each works a byte at a time: a loop written in Swift or C would be recognized by the optimizer
// and replaced with a call to the very function being written, and a byte access cannot fault on
// alignment while the MMU is off.
//
// All three live in one section, `.text.compiler_runtime`, which `Boot/kernel.ld` keeps whole.

    .section .text.compiler_runtime, "ax"

// memset: fills `count` bytes at `destination` with the low byte of `value`.
//
// Who calls it: code LLVM generates to zero or fill memory.
// Exception level: any.
// Reads: x0, destination; w1, value; x2, count. Returns: x0, destination, unchanged.
// Clobbers: x2, x3.
// Stack: none.
    .global memset
    .type   memset, %function
memset:
    // Walk a cursor so x0 still holds the destination when the function returns.
    mov     x3, x0
1:  cbz     x2, 2f
    strb    w1, [x3], #1
    sub     x2, x2, #1
    b       1b
2:  ret
    .size   memset, . - memset

// memcpy: copies `count` bytes from `source` to `destination`; the two must not overlap.
//
// Who calls it: code LLVM generates to copy values.
// Exception level: any.
// Reads: x0, destination; x1, source; x2, count. Returns: x0, destination, unchanged.
// Clobbers: x1, x2, x3, w4.
// Stack: none.
    .global memcpy
    .type   memcpy, %function
memcpy:
    // Copy forwards, one byte per step, with a cursor so x0 is returned unchanged.
    mov     x3, x0
1:  cbz     x2, 2f
    ldrb    w4, [x1], #1
    strb    w4, [x3], #1
    sub     x2, x2, #1
    b       1b
2:  ret
    .size   memcpy, . - memcpy

// memmove: copies `count` bytes from `source` to `destination`; the two may overlap.
//
// Who calls it: code LLVM generates to copy values whose storage may overlap.
// Exception level: any.
// Reads: x0, destination; x1, source; x2, count. Returns: x0, destination, unchanged.
// Clobbers: x1, x2, x3, w4.
// Stack: none.
    .global memmove
    .type   memmove, %function
memmove:
    // A destination at or below the source never overwrites a byte not yet read, so a forward
    // copy is safe and memcpy does it.
    cmp     x0, x1
    b.ls    memcpy

    // Otherwise copy backwards, from the last byte down, for the same reason.
    add     x1, x1, x2
    add     x3, x0, x2
1:  cbz     x2, 2f
    ldrb    w4, [x1, #-1]!
    strb    w4, [x3, #-1]!
    sub     x2, x2, #1
    b       1b
2:  ret
    .size   memmove, . - memmove
