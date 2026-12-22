/*
 * The standard input of a Swift program in a box: what input.swift, start.c and the host test of
 * input.swift (Tests/Programs/swift-input-test.c) share.
 */

#ifndef SOMEOS_SWIFT_INPUT_H
#define SOMEOS_SWIFT_INPUT_H

#include "program.h"

/* Reads up to `length` bytes into `buffer`, waiting while there are none; returns how many, 0 at the end
 * of the input, or a negative refusal. start.c makes the kernel's `read` call; the host test answers
 * from a script instead. */
long input_read(unsigned char *_Nullable buffer, unsigned long length);

/* Swift's input hook: the standard library's `readLine` calls it, and releases the line with `free`.
 * Returns the line's bytes, or -1 at the end of the input and for a failure, which is remembered until
 * the program exits (stdlib/public/stubs/Stubs.cpp of Swift 6.4.3). */
long swift_stdlib_readLine_stdin(unsigned char *_Nullable *_Nonnull line);

#endif
