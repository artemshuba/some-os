/*
 * The standard output of a Swift program in a box: what start.c, output.swift and the host test of
 * output.swift (Tests/Programs/swift-output-test.c) share.
 */

#ifndef SOMEOS_SWIFT_OUTPUT_H
#define SOMEOS_SWIFT_OUTPUT_H

/* How many bytes wait at most before they are written, as in the C library's port
 * (Runtime/Picolibc/console.c): more than the kernel's console channel holds, so one call can fill the
 * channel and wait for it to drain. OutputBuffer.swift has room for as many, which the host test
 * checks. */
#define OUTPUT_BUFFER_SIZE 1024

/* The status of a program that returned 0 though its output was not all written. */
#define OUTPUT_FAILURE_STATUS 1

/* What output_write returns once nobody is left to read the output. start.c holds it to the kernel's. */
#define OUTPUT_READER_GONE (-6)

/* The status of a program that ends for that reason. start.c holds it to Runtime/ABI/Trap.h, which says what
 * it means to a program's parent. */
#define OUTPUT_READER_GONE_STATUS 141

/* Hands `length` bytes to the program's output; returns how many it took, or a negative refusal.
 * start.c makes the kernel's `write` call; the host test records the request instead. */
long output_write(const char *bytes, unsigned long length);

/* Takes one byte of output, the low byte of `character`; returns it, or a negative number once any
 * output was lost. The C library's name and signature: Embedded Swift's `print` calls it for every
 * byte (stdlib/public/core/EmbeddedPrint.swift of Swift 6.4.3), and ignores what it returns. */
int putchar(int character);

/* Writes the bytes that wait, if any, before the program waits for input; returns 0, or a negative number
 * once any output was lost. Does not return when nobody is left to read it, and neither does putchar. */
int output_flush(void);

/* Ends the program with `status` at once, and writes nothing more. start.c makes the kernel's `exit` call; the
 * host test records the status instead. */
__attribute__((noreturn)) void output_stop(int status);

/* Remembers a loss of input or of diagnostics, so that the program cannot exit with 0. The output goes
 * on. */
void output_lose(void);

/* Writes what is left when the program has returned `status`; returns the status to exit with:
 * `status`, or when it is 0 and anything was lost, OUTPUT_FAILURE_STATUS or, with nobody left to read the
 * output, OUTPUT_READER_GONE_STATUS. */
int output_finish(int status);

#endif
