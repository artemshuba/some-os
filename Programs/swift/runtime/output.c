/*
 * The standard output of a Swift program in a box. Embedded Swift's `print` hands over one byte at
 * a time; this collects them and writes a line, or a full buffer, in one request, so a line costs
 * one trap.
 *
 * `print` reports no failure, so the first one is kept here until the program exits: nothing is
 * written after it, and the program cannot exit with 0. A short write counts as a failure. The
 * bytes it took are already in the console, and sending the buffer again would repeat them.
 *
 * The state is the program's own, in its zeroed data, and a program has one thread, so nothing here
 * takes a lock. It is never shared or reused: every launch gets fresh pages.
 */

#include "output.h"

/* What putchar and output_flush return for output that was lost. */
#define OUTPUT_LOST (-1)

static char output_buffer[OUTPUT_BUFFER_SIZE];
static unsigned long output_length;
static int output_failed;

/* Writes the bytes that wait, if any; returns 0, or OUTPUT_LOST after this or any earlier failure. */
static int output_flush(void) {
    unsigned long length = output_length;

    if (output_failed) {
        return OUTPUT_LOST;
    }

    if (length == 0) {
        return 0;
    }

    output_length = 0;

    if (output_write(output_buffer, length) != (long)length) {
        output_failed = 1;
        return OUTPUT_LOST;
    }

    return 0;
}

int putchar(int character) {
    unsigned char byte = (unsigned char)character;

    if (output_failed) {
        return OUTPUT_LOST;
    }

    output_buffer[output_length] = (char)byte;
    output_length += 1;

    /* One condition, so a line feed in the buffer's last place makes one request. */
    if ((byte == '\n' || output_length == OUTPUT_BUFFER_SIZE) && output_flush() != 0) {
        return OUTPUT_LOST;
    }

    return byte;
}

int output_finish(int status) {
    int flushed = output_flush();

    if (status == 0 && flushed != 0) {
        return OUTPUT_FAILURE_STATUS;
    }

    return status;
}
