/*
 * Where a freestanding C or Swift program in a box starts: `_start` calls the program's `main` with the word its parent
 * gave it, and exits with what `main` returns.
 *
 * The kernel has done what a C runtime's start-up does elsewhere: the stack pointer is at the top
 * of the box's stack, 16-byte aligned, and every segment's bytes past the file's, `.bss` included,
 * are zero. So there is nothing to set up.
 */

#include "Trap.h"

/* The program's own entry, which each freestanding program defines. */
int main(long argument);

/* The first instruction a box runs, placed first in the image by Programs/box.ld. */
__attribute__((noreturn, used, section(".text.start"))) void _start(long argument) {
    trap_exit(main(argument));
}
