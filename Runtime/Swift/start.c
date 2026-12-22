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
#include "input.h"

/* The handles a program's grants come under: its output, its diagnostics and its input. A program that was
 * given fewer is refused at the others. */
#define OUTPUT_HANDLE 1
#define DIAGNOSTICS_HANDLE 2
#define INPUT_HANDLE 3

_Static_assert(INPUT_UNAVAILABLE == -TRAP_ERROR_BAD_HANDLE, "the refusal of a handle that names nothing");
_Static_assert(INPUT_LINE_DISCARDED == -TRAP_ERROR_LINE_DISCARDED, "the refusal of a discarded line");
_Static_assert(OUTPUT_READER_GONE == -TRAP_ERROR_READER_GONE, "the refusal of a pipe without a reader");
_Static_assert(OUTPUT_READER_GONE_STATUS == TRAP_STATUS_READER_GONE, "the status of a program without a reader");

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
    return trap_write(OUTPUT_HANDLE, bytes, length);
}

long diagnostics_write(const unsigned char *bytes, unsigned long length) {
    return trap_write(DIAGNOSTICS_HANDLE, (const char *)bytes, length);
}

long input_read(unsigned char *buffer, unsigned long length) {
    return trap_read(INPUT_HANDLE, buffer, length);
}

void output_stop(int status) {
    trap_exit(status);
}

void program_exit(int status) {
    trap_exit(output_finish(status));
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

    program_exit(main((int)word_count, list != NULL ? list : no_words));
}
