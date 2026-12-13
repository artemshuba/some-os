/*
 * The first C program in a box, with no library: it writes one line to the console it was handed,
 * then exits with 0, or with 1 when the line was not all written.
 */

#include "Trap.h"

/* The handle the boot hands this program its console under. */
#define CONSOLE_HANDLE 1

static const char message[] = "hello from a box, in C\n";

int main(long argument) {
    (void)argument;
    unsigned long length = sizeof message - 1;
    return trap_write(CONSOLE_HANDLE, message, length) == (long)length ? 0 : 1;
}
