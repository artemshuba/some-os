/*
 * Where a Swift program in a box starts and ends: `_start` keeps the words the kernel gave the program,
 * calls the entry the compiler makes for `@main`, then writes what is left of the output and exits. The
 * program itself knows neither the trap interface nor its console's handle.
 *
 * As for a C program (Runtime/C/start.c), the kernel has set the stack and zeroed `.bss`, so
 * there is nothing to set up.
 */

#include <stddef.h>

#include "Trap.h"
#include "arguments.h"
#include "output.h"

/* The handle the shell hands a program its console under: its first and only grant. */
#define CONSOLE_HANDLE 1

/* The entry the compiler makes for `@main`, with C's signature (emitArtificialTopLevel in
 * lib/SILGen/SILGenFunction.cpp of Swift 6.4.3). It returns 0 when `static func main()` returns. */
int main(int argument_count, char **arguments);

/* The kernel's record (Kernel/Support/Box/BoxArguments.swift); no words when it made none. */
static long word_count;
static char **words;

long program_argument_count(void) {
    return word_count;
}

const unsigned char *program_argument(long index) {
    return index >= 0 && index < word_count ? (const unsigned char *)words[index] : NULL;
}

long output_write(const char *bytes, unsigned long length) {
    return trap_write(CONSOLE_HANDLE, bytes, length);
}

/* The first instruction a box runs, placed first in the image by Runtime/ABI/box.ld. The word the
 * kernel leaves in x0 is the program's own and never an argument count. A program started with words
 * has their count in x1 and the address of their list, which a null pointer ends, in x2; both are zero
 * for one started without. */
__attribute__((noreturn, used, section(".text.start"))) void _start(long own_word, long count, char **list) {
    char *no_words[] = {NULL};

    (void)own_word;

    if (list != NULL) {
        word_count = count;
        words = list;
    }

    trap_exit(output_finish(main((int)word_count, list != NULL ? list : no_words)));
}
