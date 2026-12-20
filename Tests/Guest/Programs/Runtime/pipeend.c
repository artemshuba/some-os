/*
 * One end of a pipe, or both, at the trap interface itself: what `write` and `read` do with a pipe, whatever
 * a language's runtime makes of it.
 *
 * Its parent (PipeDemonstration) hands it the writing end at handle 1, an input of the console's kind at
 * handle 2 and the reading end at handle 3, leaving out what its part does not use, and says in x0 which
 * part it plays. It exits with 0 when everything was as it should be, or with the number of the check that
 * failed. The parts and the counts are the parent's too: change both together.
 */

#include "Trap.h"

#define OUTPUT 1
#define CONTROL 2
#define INPUT 3

/* The parts. */
#define SEND_ALL 0
#define RECEIVE_ALL 1
#define SEND_FOREVER 2
#define RECEIVE_TO_END 3
#define HOLD 4
#define CHECK 5

/* How many bytes SEND_ALL sends and RECEIVE_ALL expects: many times what a pipe holds. */
#define TRANSFER_SIZE 65536

/* How many bytes one request sends. It does not divide what a pipe holds, so a full pipe cuts one short. */
#define REQUEST_SIZE 1000

/* What a pipe holds (BytePipe.capacity), and so what one `read` gives at most. */
#define PIPE_SIZE 1024

#define PAGE_SIZE 4096

/* The bytes count up to this and start again. A prime, so that no lost request, read or buffer leaves the
 * bytes after it where they would have been. */
#define PATTERN_PERIOD 251

/* How many bytes CHECK sends through, and how many of them its first read asks for. */
#define CHECK_SIZE 100
#define FIRST_READ_SIZE 64

/* Where a range that crosses into another page, or out of the program's memory, starts before the edge. */
#define EDGE 8

/* What a refused read must leave alone. */
#define UNTOUCHED 0xee

static unsigned char buffer[2 * PAGE_SIZE] __attribute__((aligned(PAGE_SIZE)));

static unsigned char pattern(unsigned long position) {
    return (unsigned char)(position % PATTERN_PERIOD);
}

static void fill(unsigned char *bytes, unsigned long length, unsigned long position) {
    for (unsigned long index = 0; index < length; index += 1) {
        bytes[index] = pattern(position + index);
    }
}

static int holds_pattern(const unsigned char *bytes, unsigned long length, unsigned long position) {
    for (unsigned long index = 0; index < length; index += 1) {
        if (bytes[index] != pattern(position + index)) {
            return 0;
        }
    }

    return 1;
}

/* Every request is taken whole, however often the pipe fills, while a reader is left. */
static int send_all(void) {
    for (unsigned long sent = 0; sent < TRANSFER_SIZE;) {
        unsigned long length = TRANSFER_SIZE - sent < REQUEST_SIZE ? TRANSFER_SIZE - sent : REQUEST_SIZE;
        fill(buffer, length, sent);

        if (trap_write(OUTPUT, buffer, length) != (long)length) {
            return 1;
        }

        sent += length;
    }

    return 0;
}

/* Every byte arrives once and in order, the last ones after the writer left, and the end stays. */
static int receive_all(void) {
    unsigned long received = 0;
    long count;

    while ((count = trap_read(INPUT, buffer, sizeof buffer)) > 0) {
        if (count > PIPE_SIZE || !holds_pattern(buffer, (unsigned long)count, received)) {
            return 1;
        }

        received += (unsigned long)count;
    }

    if (count != 0 || received != TRANSFER_SIZE) {
        return 2;
    }

    return trap_read(INPUT, buffer, sizeof buffer) == 0 ? 0 : 3;
}

/* Nobody reads, so the second request fills the pipe and waits. Once the reader is gone that request says how
 * much the pipe took of it, and every later one is refused. */
static int send_forever(void) {
    if (trap_write(OUTPUT, buffer, REQUEST_SIZE) != REQUEST_SIZE) {
        return 1;
    }

    if (trap_write(OUTPUT, buffer, REQUEST_SIZE) != PIPE_SIZE - REQUEST_SIZE) {
        return 2;
    }

    if (trap_write(OUTPUT, buffer, REQUEST_SIZE) != -TRAP_ERROR_READER_GONE
        || trap_write(OUTPUT, buffer, 1) != -TRAP_ERROR_READER_GONE) {
        return 3;
    }

    return trap_write(OUTPUT, buffer, 0) == 0 ? 0 : 4;
}

/* The writer sends nothing, so the first read waits for its end. */
static int receive_to_end(void) {
    if (trap_read(INPUT, buffer, sizeof buffer) != 0) {
        return 1;
    }

    return trap_read(INPUT, buffer, sizeof buffer) == 0 ? 0 : 2;
}

/* Does nothing with its end until its parent speaks, and then fails. */
static int hold(void) {
    if (trap_read(CONTROL, buffer, 1) == 1) {
        __builtin_trap();
    }

    return 1;
}

/* Holds both ends of one pipe, which is empty, so a call that waited by mistake would never return. */
static int check(void) {
    /* 1. Each end does one thing only, even with zero bytes. */
    if (trap_read(OUTPUT, buffer, 1) != -TRAP_ERROR_BAD_HANDLE
        || trap_write(INPUT, buffer, 1) != -TRAP_ERROR_BAD_HANDLE
        || trap_read(OUTPUT, buffer, 0) != -TRAP_ERROR_BAD_HANDLE
        || trap_write(INPUT, buffer, 0) != -TRAP_ERROR_BAD_HANDLE) {
        return 1;
    }

    /* 2. Zero bytes are neither waited for nor looked at. */
    if (trap_write(OUTPUT, (const void *)0, 0) != 0 || trap_read(INPUT, (void *)0, 0) != 0) {
        return 2;
    }

    /* 3. A range that leaves the program's memory sends nothing, not even its valid part. */
    unsigned char *heap = (unsigned char *)trap_grow_heap(1) - PAGE_SIZE;
    unsigned char *end = heap + PAGE_SIZE;

    if (trap_write(OUTPUT, end - EDGE, 2 * EDGE) != -TRAP_ERROR_BAD_ADDRESS
        || trap_write(OUTPUT, (const void *)0, 1) != -TRAP_ERROR_BAD_ADDRESS) {
        return 3;
    }

    /* 4. One request from the last page of the program and the first of its heap, whose frames do not follow
     * each other: the pipe gets both parts. */
    fill(heap - EDGE, CHECK_SIZE, 0);

    if (trap_write(OUTPUT, heap - EDGE, CHECK_SIZE) != CHECK_SIZE) {
        return 4;
    }

    /* 5. A read into memory that cannot be written takes nothing and changes nothing. */
    fill(buffer, sizeof buffer, 0);

    for (unsigned long index = 0; index < EDGE; index += 1) {
        end[-1 - (long)index] = UNTOUCHED;
    }

    if (trap_read(INPUT, (void *)&check, 1) != -TRAP_ERROR_BAD_ADDRESS
        || trap_read(INPUT, end - EDGE, 2 * EDGE) != -TRAP_ERROR_BAD_ADDRESS) {
        return 5;
    }

    for (unsigned long index = 0; index < EDGE; index += 1) {
        if (end[-1 - (long)index] != UNTOUCHED) {
            return 5;
        }
    }

    /* 6. All of it is still there. A read takes what it asks for, here across a page's edge, and the next one
     * gets the rest though it asks for more. */
    if (trap_read(INPUT, buffer + PAGE_SIZE - EDGE, FIRST_READ_SIZE) != FIRST_READ_SIZE
        || !holds_pattern(buffer + PAGE_SIZE - EDGE, FIRST_READ_SIZE, 0)
        || trap_read(INPUT, buffer, sizeof buffer) != CHECK_SIZE - FIRST_READ_SIZE
        || !holds_pattern(buffer, CHECK_SIZE - FIRST_READ_SIZE, FIRST_READ_SIZE)) {
        return 6;
    }

    return 0;
}

int main(long part) {
    switch (part) {
    case SEND_ALL: return send_all();
    case RECEIVE_ALL: return receive_all();
    case SEND_FOREVER: return send_forever();
    case RECEIVE_TO_END: return receive_to_end();
    case HOLD: return hold();
    case CHECK: return check();
    default: return -1;
    }
}
