/*
 * A box that writes to its console for ever, with no library. Its parent never reads that console,
 * so the channel fills and the box waits in its write for room; its parent stops it there, and the
 * box must end at once though nobody makes room.
 */

#include "Trap.h"

/* The handle the boot hands this program its console under. */
#define CONSOLE_HANDLE 1

static const char line[] = "flooding the console\n";

int main(long argument) {
    (void)argument;

    for (;;) {
        trap_write(CONSOLE_HANDLE, line, sizeof line - 1);
    }
}
