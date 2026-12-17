// The C library functions the compiler calls on its own, and nothing else.
//
// Embedded Swift has no C library underneath it, yet LLVM inserts calls to memset and memcpy for
// zeroing, filling and copying memory (Embedded Swift documentation, "Managing external
// dependencies"). memmove is not listed there; it is LLVM's form of the copy for storage that may
// overlap, provided so such a copy links. This file is the one place the three are defined.
//
// Each works a byte at a time: a loop written in Swift or C would be recognized by the optimizer
// and replaced with a call to the very function being written, and a byte access cannot fault on
// alignment in any kind of memory.
//
// All three live in one section, `.text.compiler_runtime`, which `Boot/kernel.ld` keeps whole.
//
// Each also has a second name, `arch_runtime_fill`, `arch_runtime_copy` and `arch_runtime_move`,
// at the same address. The compiler knows the standard names and may fold or replace a call to
// them; a call to a second name is made as written. `Machine/CompilerRuntimeCheck.swift` tests the
// three at boot through them.

    .section .text.compiler_runtime, "ax"

// memset: fills `count` bytes at `destination` with the low byte of `value`.
//
// Who calls it: code LLVM generates to zero or fill memory; `CompilerRuntimeCheck`, as
//   arch_runtime_fill.
// Exception level: any.
// Reads: x0, destination; w1, value; x2, count. Returns: x0, destination, unchanged.
// Clobbers: x2, x3.
// Stack: none.
    .global memset
    .type   memset, %function
    .global arch_runtime_fill
    .type   arch_runtime_fill, %function
memset:
arch_runtime_fill:
    // Walk a cursor so x0 still holds the destination when the function returns.
    mov     x3, x0
1:  cbz     x2, 2f
    strb    w1, [x3], #1
    sub     x2, x2, #1
    b       1b
2:  ret
    .size   memset, . - memset
    .size   arch_runtime_fill, . - arch_runtime_fill

// memcpy: copies `count` bytes from `source` to `destination`; the two must not overlap.
//
// Who calls it: code LLVM generates to copy values; `CompilerRuntimeCheck`, as arch_runtime_copy.
// Exception level: any.
// Reads: x0, destination; x1, source; x2, count. Returns: x0, destination, unchanged.
// Clobbers: x1, x2, x3, w4.
// Stack: none.
    .global memcpy
    .type   memcpy, %function
    .global arch_runtime_copy
    .type   arch_runtime_copy, %function
memcpy:
arch_runtime_copy:
    // Copy forwards, one byte per step, with a cursor so x0 is returned unchanged.
    mov     x3, x0
1:  cbz     x2, 2f
    ldrb    w4, [x1], #1
    strb    w4, [x3], #1
    sub     x2, x2, #1
    b       1b
2:  ret
    .size   memcpy, . - memcpy
    .size   arch_runtime_copy, . - arch_runtime_copy

// memmove: copies `count` bytes from `source` to `destination`; the two may overlap.
//
// Who calls it: code LLVM generates to copy values whose storage may overlap;
//   `CompilerRuntimeCheck`, as arch_runtime_move.
// Exception level: any.
// Reads: x0, destination; x1, source; x2, count. Returns: x0, destination, unchanged.
// Clobbers: x1, x2, x3, w4.
// Stack: none.
    .global memmove
    .type   memmove, %function
    .global arch_runtime_move
    .type   arch_runtime_move, %function
memmove:
arch_runtime_move:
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
    .size   arch_runtime_move, . - arch_runtime_move

// sqrtf: Swift's Float.squareRoot() calls this freestanding C entry point.
// Arm DDI 0487 M.d, C7.2.199, FSQRT (scalar), single precision.
// Exception level: EL1 with FP enabled. Reads and returns s0 under the current FPCR.
// Clobbers: v0 and floating-point status flags. Stack: none.
// Keep it separate so profiles without a square root omit it.
    .section .text.sqrtf, "ax"
    .global sqrtf
    .type   sqrtf, %function
sqrtf:
    fsqrt   s0, s0
    ret
    .size   sqrtf, . - sqrtf
