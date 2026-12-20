/*
 * The trap interface as a program in a box sees it: `svc #0`, the call's number in x8, its
 * arguments in x0 to x5, the result in x0, a refusal as its code negated.
 *
 * The numbers are plain macros, so assembly and C include the same file; C also gets one inline
 * function per call. The kernel's side is Kernel/Support/Box/TrapCall.swift and TrapError.swift;
 * the host test TrapHeaderTests reads this file and fails when a number here differs from theirs.
 */

#ifndef SOMEOS_TRAP_H
#define SOMEOS_TRAP_H

/* The calls: TrapCall.Number. */
#define TRAP_CALL_WRITE 1
#define TRAP_CALL_EXIT 2
#define TRAP_CALL_GROW_HEAP 3
#define TRAP_CALL_READ 4

/* The refusals: TrapError. x0 holds the code negated. */
#define TRAP_ERROR_UNKNOWN_CALL 1
#define TRAP_ERROR_BAD_HANDLE 2
#define TRAP_ERROR_BAD_ADDRESS 3
#define TRAP_ERROR_NO_MEMORY 4
#define TRAP_ERROR_LINE_DISCARDED 5
#define TRAP_ERROR_READER_GONE 6

/* The status a program exits with when it stops only because nobody is left to read its output:
 * TrapCall.readerGoneStatus. The kernel gives it no meaning; a parent may. */
#define TRAP_STATUS_READER_GONE 141

#ifndef __ASSEMBLER__

/* Makes the call `number` with three arguments; returns x0. Only x0 changes: the kernel restores
 * every other register a box has. */
static inline long trap_call(long number, long first, long second, long third) {
    register long x8 __asm__("x8") = number;
    register long x0 __asm__("x0") = first;
    register long x1 __asm__("x1") = second;
    register long x2 __asm__("x2") = third;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory");
    return x0;
}

/* Writes `length` bytes from `buffer` to the capability `handle` names; returns how many were
 * written, or -TRAP_ERROR_BAD_HANDLE or -TRAP_ERROR_BAD_ADDRESS. A pipe whose reader leaves takes fewer than
 * all, and then answers -TRAP_ERROR_READER_GONE for good. */
static inline long trap_write(long handle, const void *buffer, unsigned long length) {
    return trap_call(TRAP_CALL_WRITE, handle, (long)buffer, (long)length);
}

/* Reads up to `length` bytes into `buffer` from the input `handle` names, waiting while there are none;
 * returns how many it read, which may be fewer, 0 at the end of the input, or -TRAP_ERROR_BAD_HANDLE,
 * -TRAP_ERROR_BAD_ADDRESS or -TRAP_ERROR_LINE_DISCARDED. A refused call leaves the buffer and the input as
 * they were, but for the discarded line, which is reported once. */
static inline long trap_read(long handle, void *buffer, unsigned long length) {
    return trap_call(TRAP_CALL_READ, handle, (long)buffer, (long)length);
}

/* Maps `page_count` pages of zeroes at the end of the box's heap; returns the heap's new end, or
 * -TRAP_ERROR_NO_MEMORY. Zero pages returns the end as it is. */
static inline long trap_grow_heap(unsigned long page_count) {
    return trap_call(TRAP_CALL_GROW_HEAP, (long)page_count, 0, 0);
}

/* Ends the box with `status`. */
__attribute__((noreturn)) static inline void trap_exit(long status) {
    trap_call(TRAP_CALL_EXIT, status, 0, 0);
    __builtin_trap();
}

#endif

#endif
