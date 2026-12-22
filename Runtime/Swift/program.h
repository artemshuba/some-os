/*
 * What the Swift files compiled into every program need from the rest of its runtime: the words it was
 * started with, its input, its diagnostics and its exit. start.c and input.swift define them. All of it is
 * the runtime's own, not for programs, which use CommandLine, readLine, StandardInput, StandardError and
 * exit.
 */

#ifndef SOMEOS_SWIFT_PROGRAM_H
#define SOMEOS_SWIFT_PROGRAM_H

#include "output.h"

/* How many words there are, the program's name included; 0 when the kernel gave none. */
long program_argument_count(void);

/* Word `index`, ended by a NUL; NULL from program_argument_count() on. Lives as long as the program. */
const unsigned char *_Nullable program_argument(long index);

/* Reads the next line of input, its line feed included, into memory the caller releases with `free`, and
 * writes the waiting output first. Returns how many bytes it has, 0 at the end of the input, or the
 * kernel's refusal, negative. `line` is set only when there are bytes. */
long input_line(unsigned char *_Nullable *_Nonnull line);

/* What input_line returns when the program has no input, and for a line that was thrown away. */
#define INPUT_UNAVAILABLE (-2)
#define INPUT_LINE_DISCARDED (-5)

/* Hands `length` bytes to the program's diagnostics; returns how many they took, or a negative refusal. */
long diagnostics_write(const unsigned char *_Nullable bytes, unsigned long length);

/* Writes the waiting output and ends the program with `status`, or with the status of a failure when it
 * is 0 and any input or output was lost. */
__attribute__((noreturn)) void program_exit(int status);

#endif
