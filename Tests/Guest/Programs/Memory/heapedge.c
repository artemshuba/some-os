/*
 * A box whose heap starts on the last page before a 2 MiB line, so that growing it past the line
 * needs a new translation table as well as the pages. It asks for the whole budget and then for one
 * page fewer each time until the kernel says yes: a request whose pages fit the budget but whose
 * table does not must be refused whole, leaving nothing mapped, so that the next, smaller one is
 * given from the same heap end. Then it checks every page it got is zero and writable.
 *
 * heapedge.ld, beside this file, adds its `.edge` section to the layout of Runtime/ABI/box.ld, on the
 * second page before the line, as the last of its segments, so its heap starts on the line's last
 * page.
 */

#include "Trap.h"

/* The handle the boot hands the box its console under. */
#define CONSOLE_HANDLE 1

/* The page, and the 2 MiB line past which the heap needs a table of its own. */
#define PAGE_SIZE 4096UL
#define TABLE_LINE 0x8000200000UL

/* More pages than the box's budget of 64 frames holds; the first request. */
#define FIRST_REQUEST 64

/* A value no page of zeroes holds. */
#define PATTERN 0x5a5a5a5a5a5a5a5aUL

/* The statuses: the heap did not start where the layout puts it; no request was given; one was
 * given, but not from the heap's end as it was; it did not cross the line; a page was not zero. */
#define WRONG_START 1
#define NEVER_GIVEN 2
#define WRONG_END 3
#define NOT_ACROSS 4
#define NOT_ZERO 5

/* A word on the page before the line, the program's last segment, so the heap starts at the line's
 * last page. Volatile, so the compiler keeps it. */
__attribute__((section(".edge"), used)) static volatile unsigned long edge = 1;

/* Whether the `pages` pages from `start` were zero; writes the pattern into each either way. */
static int were_zero(unsigned long start, unsigned long pages) {
    int zero = 1;

    for (unsigned long page = 0; page < pages; page += 1) {
        volatile unsigned long *word = (volatile unsigned long *)(start + page * PAGE_SIZE);
        zero = zero && *word == 0 && word[PAGE_SIZE / sizeof *word - 1] == 0;
        *word = PATTERN;
    }

    return zero;
}

int main(long argument) {
    static const char line[] = "the most its budget holds, across a table line, after refusals that changed nothing\n";
    (void)argument;

    unsigned long start = (unsigned long)trap_grow_heap(0);

    if (start != TABLE_LINE - PAGE_SIZE || edge != 1) {
        return WRONG_START;
    }

    long end = -1;
    unsigned long pages = FIRST_REQUEST;

    while (pages > 0 && (end = trap_grow_heap(pages)) < 0) {
        pages -= 1;
    }

    if (end < 0) {
        return NEVER_GIVEN;
    }

    if ((unsigned long)end != start + pages * PAGE_SIZE) {
        return WRONG_END;
    }

    if ((unsigned long)end <= TABLE_LINE) {
        return NOT_ACROSS;
    }

    if (!were_zero(start, pages)) {
        return NOT_ZERO;
    }

    trap_write(CONSOLE_HANDLE, line, sizeof line - 1);
    return 0;
}
