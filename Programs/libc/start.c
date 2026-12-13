/*
 * Where a C program that uses the C library starts: `_start` runs the program's constructors, then
 * `main`, and passes its result to `exit`, which runs the destructors and what the program
 * registered with `atexit`, and then `_exit` (system.c), which writes what the console holds.
 *
 * As for the programs with no library (Programs/runtime/start.c), the kernel has set the stack and
 * zeroed `.bss`. picolibc needs nothing else before `main`: it is built with no thread-local
 * storage, so there is no thread pointer to set. Programs/box.ld gives the lists of constructors
 * and destructors the names picolibc reads.
 */

#include <stdlib.h>
#include <sys/_initfini.h>

int main(void);

/* The first instruction a box runs, placed first in the image by Programs/box.ld. */
__attribute__((noreturn, used, section(".text.start"))) void _start(void) {
    __libc_init_array();
    exit(main());
}
