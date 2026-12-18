/*
 * A box that checks the pages it was given are zero, then leaves them dirty: its zeroed data and a
 * page of heap. The boot runs hundreds of it in turn, so each gets page frames the one before it
 * wrote, and exits with 0 only if the kernel zeroed them first.
 */

#include "Trap.h"

/* How many words a page holds, and a value no page of zeroes holds. */
#define WORDS_PER_PAGE 512
#define PATTERN 0xa5a5a5a5a5a5a5a5UL

/* A page of the program's zeroed data. Volatile, so the compiler keeps every access. */
static volatile unsigned long zeroed[WORDS_PER_PAGE];

/* Whether the `count` words at `words` are zero; writes the pattern over them either way. */
static int was_zero(volatile unsigned long *words, unsigned long count) {
    int zero = 1;

    for (unsigned long index = 0; index < count; index += 1) {
        zero = zero && words[index] == 0;
        words[index] = PATTERN;
    }

    return zero;
}

int main(long argument) {
    (void)argument;

    if (!was_zero(zeroed, WORDS_PER_PAGE)) {
        return 1;
    }

    long start = trap_grow_heap(0);

    if (trap_grow_heap(1) <= start) {
        return 2;
    }

    return was_zero((volatile unsigned long *)start, WORDS_PER_PAGE) ? 0 : 3;
}
