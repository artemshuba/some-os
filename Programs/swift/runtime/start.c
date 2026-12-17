/*
 * Where a Swift program in a box starts and ends: `_start` calls the entry the compiler makes for
 * `@main`, then writes what is left of the output and exits. The program itself knows neither the
 * trap interface nor its console's handle.
 *
 * As for a C program (Programs/runtime/start.c), the kernel has set the stack and zeroed `.bss`, so
 * there is nothing to set up.
 */

#include "Trap.h"
#include "output.h"

/* The handle the shell hands a program its console under: its first and only grant. */
#define CONSOLE_HANDLE 1

/* The entry the compiler makes for `@main`, with C's signature (emitArtificialTopLevel in
 * lib/SILGen/SILGenFunction.cpp of Swift 6.4.3). It returns 0 when `static func main()` returns. */
int main(int argument_count, char **arguments);

long output_write(const char *bytes, unsigned long length) {
    return trap_write(CONSOLE_HANDLE, bytes, length);
}

/* The first instruction a box runs, placed first in the image by Programs/box.ld. The word the
 * kernel leaves in x0 is not an argument count, so it is not passed on: a program has no arguments,
 * and their list holds only the null pointer that ends it. */
__attribute__((noreturn, used, section(".text.start"))) void _start(void) {
    char *arguments[] = {0};

    trap_exit(output_finish(main(0, arguments)));
}
