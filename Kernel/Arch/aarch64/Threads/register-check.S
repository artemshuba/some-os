// A check that a call keeps the registers AAPCS64 says it must, for the boot's demonstration that a
// thread switch keeps them: x19 to x28 and d8 to d15. Declared in `include/ArchAssembly.h`, through
// which only `Machine+Threads.swift` calls it.

// The frame: x29 and x30, then the caller's x19 to x28 and d8 to d15, which this routine must keep
// for its own caller since it overwrites them.
//
//   0    x29, x30                  16 bytes
//   16   x19 ... x28, in pairs     80 bytes
//   96   d8 ... d15, in pairs      64 bytes
//   160  the end
    .equ    CHECK_FRAME_SIZE, 160

// arch_check_callee_saved: fills x19 to x28 and d8 to d15 with values that depend on the stack, calls
// a function, and counts the registers that came back changed.
//
// Register n of the eighteen gets SP plus n. SP differs on every thread's stack, so a callee that
// switches threads and resumes this one with another thread's registers is seen. x29 and x30 are
// left out: they hold this routine's own frame and return address.
//
// Exception level: EL1, thread context.
// Reads: x0, the function to call, which takes and returns nothing.
// Returns: x0, how many of the eighteen registers changed across the call. Clobbers: x9 to x11 and
//   every register the called function may change.
// Stack: CHECK_FRAME_SIZE bytes, 16-byte aligned.
    .section .text.arch_check_callee_saved, "ax"
    .global arch_check_callee_saved
    .type   arch_check_callee_saved, %function
arch_check_callee_saved:
    stp     x29, x30, [sp, #-CHECK_FRAME_SIZE]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    stp     x27, x28, [sp, #80]
    stp     d8, d9, [sp, #96]
    stp     d10, d11, [sp, #112]
    stp     d12, d13, [sp, #128]
    stp     d14, d15, [sp, #144]

    mov     x9, x0
    add     x19, sp, #1
    add     x20, sp, #2
    add     x21, sp, #3
    add     x22, sp, #4
    add     x23, sp, #5
    add     x24, sp, #6
    add     x25, sp, #7
    add     x26, sp, #8
    add     x27, sp, #9
    add     x28, sp, #10
    add     x10, sp, #11
    fmov    d8, x10
    add     x10, sp, #12
    fmov    d9, x10
    add     x10, sp, #13
    fmov    d10, x10
    add     x10, sp, #14
    fmov    d11, x10
    add     x10, sp, #15
    fmov    d12, x10
    add     x10, sp, #16
    fmov    d13, x10
    add     x10, sp, #17
    fmov    d14, x10
    add     x10, sp, #18
    fmov    d15, x10

    blr     x9

    // SP is back where it was, so each expected value can be made again.
    mov     x0, #0
    add     x10, sp, #1
    cmp     x19, x10
    cinc    x0, x0, ne
    add     x10, sp, #2
    cmp     x20, x10
    cinc    x0, x0, ne
    add     x10, sp, #3
    cmp     x21, x10
    cinc    x0, x0, ne
    add     x10, sp, #4
    cmp     x22, x10
    cinc    x0, x0, ne
    add     x10, sp, #5
    cmp     x23, x10
    cinc    x0, x0, ne
    add     x10, sp, #6
    cmp     x24, x10
    cinc    x0, x0, ne
    add     x10, sp, #7
    cmp     x25, x10
    cinc    x0, x0, ne
    add     x10, sp, #8
    cmp     x26, x10
    cinc    x0, x0, ne
    add     x10, sp, #9
    cmp     x27, x10
    cinc    x0, x0, ne
    add     x10, sp, #10
    cmp     x28, x10
    cinc    x0, x0, ne
    add     x10, sp, #11
    fmov    x11, d8
    cmp     x11, x10
    cinc    x0, x0, ne
    add     x10, sp, #12
    fmov    x11, d9
    cmp     x11, x10
    cinc    x0, x0, ne
    add     x10, sp, #13
    fmov    x11, d10
    cmp     x11, x10
    cinc    x0, x0, ne
    add     x10, sp, #14
    fmov    x11, d11
    cmp     x11, x10
    cinc    x0, x0, ne
    add     x10, sp, #15
    fmov    x11, d12
    cmp     x11, x10
    cinc    x0, x0, ne
    add     x10, sp, #16
    fmov    x11, d13
    cmp     x11, x10
    cinc    x0, x0, ne
    add     x10, sp, #17
    fmov    x11, d14
    cmp     x11, x10
    cinc    x0, x0, ne
    add     x10, sp, #18
    fmov    x11, d15
    cmp     x11, x10
    cinc    x0, x0, ne

    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x25, x26, [sp, #64]
    ldp     x27, x28, [sp, #80]
    ldp     d8, d9, [sp, #96]
    ldp     d10, d11, [sp, #112]
    ldp     d12, d13, [sp, #128]
    ldp     d14, d15, [sp, #144]
    ldp     x29, x30, [sp], #CHECK_FRAME_SIZE
    ret
    .size   arch_check_callee_saved, . - arch_check_callee_saved
