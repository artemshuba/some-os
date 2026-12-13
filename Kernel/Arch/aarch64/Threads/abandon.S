// The kernel's per-thread words, and code a fault can abandon: a resume point the thread returns to
// when the code it called must not go on.
//
// A thread's words are thread-local variables (`.tbss`): each kernel thread has its own block, which
// TPIDR_EL1 names (`context.S`, `kernel.ld`), so reading them touches no object and works the same in
// a fault, on the fault stack, as in the thread. They start zero in every thread.
//
//   word 0   the resume frame: SP of the frame arch_run_abandonable pushed, or 0 when none
//   word 1   the kernel depth: how many kernel entries the running code is inside
//   word 2   the allocation heap: a pointer the portable kernel stores, or null
//   word 3   the holder: a number the portable kernel stores
//
// Core decides what the last two mean; this file only keeps them per thread. Every routine follows
// the C calling convention and is declared in `include/ArchAssembly.h`.

// Each word's offset in the thread's words.
    .equ    WORD_RESUME_FRAME, 0
    .equ    WORD_DEPTH, 8
    .equ    WORD_HEAP, 16
    .equ    WORD_COUNT, 4
    .equ    WORD_BYTES, 8

// The resume frame, from the SP word 0 holds. Its layout is private to this file.
//
//   0    x19 ... x28, in pairs     80 bytes
//   80   x29, x30                  16 bytes
//   96   d8 ... d15, in pairs      64 bytes
//   160  DAIF, the depth before   16 bytes
//   176  the end
    .equ    FRAME_X19, 0
    .equ    FRAME_X29, 80
    .equ    FRAME_D8, 96
    .equ    FRAME_INTERRUPT_MASKS, 160
    .equ    RESUME_FRAME_SIZE, 176

    .if     RESUME_FRAME_SIZE % 16
    .error  "the resume frame must keep the stack 16-byte aligned"
    .endif

// What arch_run_abandonable returns: its call returned, or the code was abandoned.
    .equ    RETURNED, 0
    .equ    ABANDONED, 1

// thread_words: puts the address of the running thread's words in \register.
    .macro  thread_words register
    mrs     \register, tpidr_el1
    add     \register, \register, :tprel_hi12:arch_thread_words
    add     \register, \register, :tprel_lo12_nc:arch_thread_words
    .endm

// arch_run_abandonable: calls `entry(argument)` as code a fault may abandon.
//
// Pushes a resume frame, the registers a call must preserve and the interrupt masks, puts its SP in
// word 0, sets the depth to 0 and calls the entry. If the entry returns, clears word 0, puts the
// depth back, pops the frame and returns RETURNED. arch_abandon returns from here too, with
// ABANDONED; either way the caller sees one return, with what a call preserves as it left it.
//
// Exception level: EL1, thread context.
// Reads: x0, the entry, a C function of one pointer; x1, that pointer; words 0 and 1.
// Returns: x0, RETURNED or ABANDONED. Clobbers: what a C call may.
// Stack: RESUME_FRAME_SIZE bytes, then the entry's.
    .section .text.arch_run_abandonable, "ax"
    .global arch_run_abandonable
    .type   arch_run_abandonable, %function
arch_run_abandonable:
    sub     sp, sp, #RESUME_FRAME_SIZE
    stp     x19, x20, [sp, #(FRAME_X19 + 0)]
    stp     x21, x22, [sp, #(FRAME_X19 + 16)]
    stp     x23, x24, [sp, #(FRAME_X19 + 32)]
    stp     x25, x26, [sp, #(FRAME_X19 + 48)]
    stp     x27, x28, [sp, #(FRAME_X19 + 64)]
    stp     x29, x30, [sp, #FRAME_X29]
    stp     d8, d9, [sp, #(FRAME_D8 + 0)]
    stp     d10, d11, [sp, #(FRAME_D8 + 16)]
    stp     d12, d13, [sp, #(FRAME_D8 + 32)]
    stp     d14, d15, [sp, #(FRAME_D8 + 48)]

    // The masks and the depth to come back to, then the resume point itself.
    thread_words x9
    mrs     x10, daif
    ldr     x11, [x9, #WORD_DEPTH]
    stp     x10, x11, [sp, #FRAME_INTERRUPT_MASKS]
    mov     x10, sp
    str     x10, [x9, #WORD_RESUME_FRAME]
    str     xzr, [x9, #WORD_DEPTH]

    mov     x9, x0
    mov     x0, x1
    blr     x9

    mov     x0, #RETURNED
    b       resume
    .size   arch_run_abandonable, . - arch_run_abandonable

// arch_abandon: abandons the running code and returns from the thread's arch_run_abandonable.
//
// Every frame above the resume frame is discarded, unreturned from. When called from the fault path,
// on the fault stack with interrupts masked, it also ends the fault: clears `arch_fault_in_progress`,
// and the masks come back from the frame. No exception return runs, so the rest of PSTATE stays as
// the exception entry left it: the entry keeps PAN (`SCTLR_EL1.SPAN`, `Boot/boot.S`) and the stack
// selector, and of what it changes (BTYPE, TCO, UAO, single step) the kernel uses nothing.
//
// Exception level: EL1, thread or fault context, with a resume frame in word 0.
// Reads: word 0. Never returns to its caller.
    .section .text.arch_abandon, "ax"
    .global arch_abandon
    .type   arch_abandon, %function
arch_abandon:
    adrp    x9, arch_fault_in_progress
    str     xzr, [x9, :lo12:arch_fault_in_progress]
    thread_words x9
    ldr     x10, [x9, #WORD_RESUME_FRAME]
    mov     sp, x10
    mov     x0, #ABANDONED

// resume: clears the resume point, puts the depth back, pops the frame and returns x0 to the caller
// of arch_run_abandonable, with its interrupt masks. Shared by both routines above.
resume:
    thread_words x9
    ldp     x10, x11, [sp, #FRAME_INTERRUPT_MASKS]
    str     xzr, [x9, #WORD_RESUME_FRAME]
    str     x11, [x9, #WORD_DEPTH]
    ldp     x19, x20, [sp, #(FRAME_X19 + 0)]
    ldp     x21, x22, [sp, #(FRAME_X19 + 16)]
    ldp     x23, x24, [sp, #(FRAME_X19 + 32)]
    ldp     x25, x26, [sp, #(FRAME_X19 + 48)]
    ldp     x27, x28, [sp, #(FRAME_X19 + 64)]
    ldp     x29, x30, [sp, #FRAME_X29]
    ldp     d8, d9, [sp, #(FRAME_D8 + 0)]
    ldp     d10, d11, [sp, #(FRAME_D8 + 16)]
    ldp     d12, d13, [sp, #(FRAME_D8 + 32)]
    ldp     d14, d15, [sp, #(FRAME_D8 + 48)]
    add     sp, sp, #RESUME_FRAME_SIZE
    msr     daif, x10
    ret
    .size   arch_abandon, . - arch_abandon

// arch_thread_word: returns the running thread's word `index`.
//
// Exception level: EL1, any context.
// Reads: x0, the index, below WORD_COUNT. Returns: x0. Clobbers: x9. Stack: none.
    .section .text.arch_thread_word, "ax"
    .global arch_thread_word
    .type   arch_thread_word, %function
arch_thread_word:
    thread_words x9
    ldr     x0, [x9, x0, lsl #3]
    ret
    .size   arch_thread_word, . - arch_thread_word

// arch_set_thread_word: sets the running thread's word `index` to `value`.
//
// Exception level: EL1, any context.
// Reads: x0, the index, below WORD_COUNT; x1, the value. Clobbers: x9. Stack: none.
    .section .text.arch_set_thread_word, "ax"
    .global arch_set_thread_word
    .type   arch_set_thread_word, %function
arch_set_thread_word:
    thread_words x9
    str     x1, [x9, x0, lsl #3]
    ret
    .size   arch_set_thread_word, . - arch_set_thread_word

// arch_thread_heap: returns the running thread's word 2, as the pointer it was stored as.
//
// Exception level: EL1, any context.
// Returns: x0. Clobbers: x9. Stack: none.
    .section .text.arch_thread_heap, "ax"
    .global arch_thread_heap
    .type   arch_thread_heap, %function
arch_thread_heap:
    thread_words x9
    ldr     x0, [x9, #WORD_HEAP]
    ret
    .size   arch_thread_heap, . - arch_thread_heap

// arch_set_thread_heap: sets the running thread's word 2 to a pointer.
//
// Exception level: EL1, any context.
// Reads: x0, the pointer. Clobbers: x9. Stack: none.
    .section .text.arch_set_thread_heap, "ax"
    .global arch_set_thread_heap
    .type   arch_set_thread_heap, %function
arch_set_thread_heap:
    thread_words x9
    str     x0, [x9, #WORD_HEAP]
    ret
    .size   arch_set_thread_heap, . - arch_set_thread_heap

// The words themselves: one set per thread, all zero when the thread is made.
    .section .tbss.arch_thread_words, "awT", %nobits
    .balign WORD_BYTES
    .type   arch_thread_words, %object
arch_thread_words:
    .skip   WORD_COUNT * WORD_BYTES
    .size   arch_thread_words, . - arch_thread_words
