/*
 * The C library's standard streams in a box: stdout and stderr write to the console capability at
 * handle 1, a line at a time; stdin reads nothing.
 *
 * picolibc's stdio asks the system for one FILE with a function that writes a character
 * (doc/os.md, "stdin/stdout/stderr"). This one collects the characters and hands them to the kernel
 * in one `write` call per line, or per full buffer, so a line costs one trap rather than one per
 * character. `_exit` writes what is left (system.c).
 */

#include <stdio.h>

#include "Trap.h"
#include "console.h"

/* The handle the boot hands a program its console under. */
#define CONSOLE_HANDLE 1

/* How many characters wait before they are written: a line longer than this goes in several calls.
 * More than the kernel's console channel holds (256 bytes), so one call can fill the channel and
 * wait for it to drain. */
#define BUFFER_SIZE 1024

static char buffer[BUFFER_SIZE];
static unsigned long buffered;

int console_flush(void) {
    unsigned long written = 0;

    while (written < buffered) {
        long result = trap_write(CONSOLE_HANDLE, buffer + written, buffered - written);

        if (result <= 0) {
            buffered = 0;
            return EOF;
        }

        written += (unsigned long)result;
    }

    buffered = 0;
    return 0;
}

static int console_put(char character, FILE *file) {
    (void)file;
    buffer[buffered] = character;
    buffered += 1;

    if ((character == '\n' || buffered == BUFFER_SIZE) && console_flush() == EOF) {
        return EOF;
    }

    return (unsigned char)character;
}

static int console_get(FILE *file) {
    (void)file;
    return EOF;
}

static int console_flush_file(FILE *file) {
    (void)file;
    return console_flush();
}

static FILE console = FDEV_SETUP_STREAM(console_put, console_get, console_flush_file, _FDEV_SETUP_RW);

FILE *const stdin = &console;
FILE *const stdout = &console;
FILE *const stderr = &console;
