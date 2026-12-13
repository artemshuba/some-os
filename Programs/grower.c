/*
 * A C program that grows its heap: it asks for a few pages, checks that they are zero and its own,
 * then asks for more than its budget holds, and for more than fits below its stack, and checks that
 * both are refused. A line says each step
 * worked; the status says which step failed first, 0 when none did.
 */

#include "Trap.h"

#define CONSOLE_HANDLE 1

/* The page, and how many the first request asks for. */
#define PAGE_SIZE 4096
#define FIRST_PAGE_COUNT 4

/* More pages than a box's whole budget (HardwareDomain.budgetPageCount), so it must be refused. */
#define TOO_MANY_PAGES 1000

/* So many pages that the heap would run past the stack and the end of the address space: refused
 * before the kernel counts their bytes, which would not fit 64 bits. */
#define PAGES_PAST_THE_STACK (~0UL)

/* A value no page of zeroes holds, written to every word and read back. */
#define PATTERN 0x5a5a5a5a5a5a5a5aUL

/* Data and zeroes of the program's own, which the loader must fill from the file and with zeroes.
 * Volatile, so the compiler keeps them in `.data` and `.bss` instead of folding them away. */
static volatile unsigned long initialized = PATTERN;
static volatile unsigned long zeroed;

/* Writes the zero-terminated `text`; returns whether all of it was written. */
static int say(const char *text) {
    unsigned long length = 0;

    while (text[length] != 0) {
        length += 1;
    }

    return trap_write(CONSOLE_HANDLE, text, length) == (long)length;
}

/* Whether the heap from `start` to `end` is all zero, then holds the pattern once written. */
static int heap_is_fresh_and_writable(unsigned long *start, unsigned long *end) {
    for (unsigned long *word = start; word < end; word += 1) {
        if (*word != 0) {
            return 0;
        }

        *word = PATTERN;
    }

    for (unsigned long *word = start; word < end; word += 1) {
        if (*word != PATTERN) {
            return 0;
        }
    }

    return 1;
}

int main(long argument) {
    (void)argument;

    if (initialized != PATTERN || zeroed != 0) {
        return 1;
    }

    long start = trap_grow_heap(0);
    long end = trap_grow_heap(FIRST_PAGE_COUNT);

    if (start <= 0 || end != start + FIRST_PAGE_COUNT * PAGE_SIZE) {
        return 2;
    }

    if (!heap_is_fresh_and_writable((unsigned long *)start, (unsigned long *)end)
        || !say("4 pages of heap, zero and writable\n")) {
        return 3;
    }

    if (trap_grow_heap(TOO_MANY_PAGES) != -TRAP_ERROR_NO_MEMORY || trap_grow_heap(0) != end
        || !say("1000 more pages refused, as the budget holds fewer\n")) {
        return 4;
    }

    if (trap_grow_heap(PAGES_PAST_THE_STACK) != -TRAP_ERROR_NO_MEMORY || trap_grow_heap(0) != end
        || !say("a heap past the stack refused\n")) {
        return 5;
    }

    return 0;
}
