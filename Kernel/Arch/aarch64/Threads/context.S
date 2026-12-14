// The switch between kernel threads, and the first steps of a new one.
//
// A thread that is not running is a context word: one 64-bit word that holds its stack pointer.
// Below that stack pointer lies the switch frame, the registers a called function must preserve
// for its caller (Arm AAPCS64, release 2026Q3, "General-purpose registers" and "SIMD and
// Floating-Point registers"): x19 to x28, the frame pointer x29, the link register x30, which is
// where the switch returns to, and the lower 64 bits of v8 to v15, d8 to d15. Nothing else needs
// saving of what a call preserves: a thread leaves the CPU only by calling the switch, a function, so
// its caller has already given up every other register. PSTATE is not saved either; every switch
// runs in thread context with interrupts unmasked, so the thread that resumes finds them as it left
// them.
//
// One register is the thread's own rather than its caller's: TPIDR_EL1, the address of its
// thread-local block, where Swift's concurrency runtime keeps the running task and the kernel keeps
// its per-thread words (`abandon.S`). The frame carries it too.
//
// The words live where they never move: at the top of each thread's stack, below its thread-local
// block, and for the boot thread in the kernel's data. Every routine follows the C calling convention and is declared in
// `include/ArchAssembly.h`, through which only `Machine+Threads.swift` calls it.

// The switch frame, from the stack pointer the context word holds. Its layout is private to this
// file.
//
//   0    x19 ... x28, in pairs     80 bytes
//   80   x29, x30                  16 bytes
//   96   d8 ... d15, in pairs      64 bytes
//   160  TPIDR_EL1                  8 bytes, then 8 bytes unused
//   176  the end
    .equ    FRAME_X19, 0
    .equ    FRAME_X29, 80
    .equ    FRAME_X30, 88
    .equ    FRAME_D8, 96
    .equ    FRAME_THREAD_POINTER, 160
    .equ    SWITCH_FRAME_SIZE, 176

// The bytes at the top of a new thread's stack that hold its context word: one word, rounded up to
// keep the stack pointer below it 16-byte aligned (AAPCS64, "Stack constraints at a public
// interface").
    .equ    CONTEXT_WORD_SPACE, 16

// The comment of the BRK that stops a thread whose entry returned, which it never should.
    .equ    ENTRY_RETURNED, 0

    .if     SWITCH_FRAME_SIZE % 16
    .error  "the switch frame must keep the stack 16-byte aligned"
    .endif

// resume_from: makes the CPU run the thread whose context word is at \word: loads its stack
// pointer, pops its switch frame and returns to where that frame says. The second half of every
// switch, and the whole of a core's entry into its first thread.
//
// Reads: \word, the context word's address. Clobbers: x9, x10, and the registers the frame holds.
    .macro  resume_from word
    ldr     x9, [\word]
    mov     sp, x9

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
    ldr     x10, [sp, #FRAME_THREAD_POINTER]
    msr     tpidr_el1, x10
    add     sp, sp, #SWITCH_FRAME_SIZE
    ret
    .endm

// arch_switch_context: saves the running thread and resumes another.
//
// Exception level: EL1, thread context, interrupts unmasked. An interrupt taken in the middle is
// served on whichever stack SP names at that instruction and leaves it as it found it.
// Reads: x0, the address of the running thread's context word; x1, the address of the context word
//   of the thread to resume, whose frame a switch or arch_make_context left.
// Returns: in the resumed thread, to where it called this routine; the running thread returns here
//   only when something switches back to it. Clobbers: x9, x10 and every register the C calling
//   convention lets a call change.
// Stack: pushes the switch frame on the running stack, then pops the resumed thread's.
    .section .text.arch_switch_context, "ax"
    .global arch_switch_context
    .type   arch_switch_context, %function
arch_switch_context:
    sub     sp, sp, #SWITCH_FRAME_SIZE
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
    mrs     x10, tpidr_el1
    str     x10, [sp, #FRAME_THREAD_POINTER]

    // The switch itself: from here on the CPU runs the other thread.
    mov     x9, sp
    str     x9, [x0]
    resume_from x1
    .size   arch_switch_context, . - arch_switch_context

// arch_enter_context: makes the CPU run a thread without saving what it ran before: the entry of a
// core that has no thread yet (`Boot/boot.S`, arch_core_start).
//
// Exception level: EL1, interrupts masked, translation on.
// Reads: x0, the address of the context word of the thread to run, whose frame a switch or
//   arch_make_context left.
// Never returns: the thread goes on where its frame says, with the masks as they are.
// Stack: pops the thread's frame; what SP named before is abandoned.
    .section .text.arch_enter_context, "ax"
    .global arch_enter_context
    .type   arch_enter_context, %function
arch_enter_context:
    resume_from x0
    .size   arch_enter_context, . - arch_enter_context

// arch_make_context: prepares a new thread's stack so that a switch to it calls `entry`.
//
// Puts the thread's thread-local block at the top of the stack, zeroed, with the context word below
// it and a switch frame below that, all zero but for x19, which holds `entry`, x30, which holds
// arch_thread_start, where the switch's `ret` goes, and the thread pointer, which names the block.
//
// Exception level: EL1.
// Reads: x0, the stack's upper end, 16-byte aligned, with the stack's pages mapped read-write;
//   x1, the entry, a C function that takes nothing and never returns; `__thread_block_size`, the
//   linker's size of a thread-local block, a multiple of 16.
// Returns: x0, the address of the new context word. Clobbers: x9, x10, x11, x12.
// Stack: none of its caller's; writes the block, CONTEXT_WORD_SPACE and SWITCH_FRAME_SIZE bytes
//   below x0.
    .section .text.arch_make_context, "ax"
    .global arch_make_context
    .type   arch_make_context, %function
arch_make_context:
    // The thread-local block, zeroed: its variables all start zero (`kernel.ld` checks it).
    ldr     x12, =__thread_block_size
    sub     x12, x0, x12
    mov     x9, x12
1:  cmp     x9, x0
    b.hs    2f
    stp     xzr, xzr, [x9], #16
    b       1b

    // The context word below the block, and the switch frame below the word.
2:  sub     x9, x12, #CONTEXT_WORD_SPACE
    sub     x10, x9, #SWITCH_FRAME_SIZE
    .set    offset, 0
    .rept   SWITCH_FRAME_SIZE / 16
    stp     xzr, xzr, [x10, #offset]
    .set    offset, offset + 16
    .endr
    str     x1, [x10, #FRAME_X19]
    adrp    x11, arch_thread_start
    add     x11, x11, :lo12:arch_thread_start
    str     x11, [x10, #FRAME_X30]
    str     x12, [x10, #FRAME_THREAD_POINTER]
    str     x10, [x9]
    mov     x0, x9
    ret
    .size   arch_make_context, . - arch_make_context

// arch_thread_start: where a new thread's first switch returns to.
//
// Calls the entry arch_make_context left in x19 with a zero frame pointer and link register, which
// end a debugger's backtrace here, as in `_start`. The entry never returns; if it did, the BRK
// stops the kernel with a fault that names this place.
//
// Exception level: EL1, thread context, interrupts unmasked.
// Reads: x19, the entry. Never returns.
// Stack: the new thread's, 16-byte aligned, empty but for its context word.
    .section .text.arch_thread_start, "ax"
    .type   arch_thread_start, %function
arch_thread_start:
    mov     x29, xzr
    mov     x30, xzr
    blr     x19
    brk     #ENTRY_RETURNED
    .size   arch_thread_start, . - arch_thread_start

// arch_boot_context_word: returns the address of the boot thread's context word.
//
// Exception level: EL1.
// Reads: nothing. Returns: x0, the address. Clobbers: x0.
// Stack: none.
    .section .text.arch_boot_context_word, "ax"
    .global arch_boot_context_word
    .type   arch_boot_context_word, %function
arch_boot_context_word:
    adrp    x0, boot_context_word
    add     x0, x0, :lo12:boot_context_word
    ret
    .size   arch_boot_context_word, . - arch_boot_context_word

// The boot thread's context word: the boot stack has no room set aside at its top, so its word
// lies in the zeroed data. Written only by arch_switch_context.
    .section .bss.boot_context_word, "aw", %nobits
    .balign 8
boot_context_word:
    .quad   0
