/*
 * The words a Swift program in a box was started with: start.c keeps them, and CommandLine.swift,
 * compiled into every program, reads them. Both functions are the runtime's own, not for programs.
 */

#ifndef SOMEOS_SWIFT_ARGUMENTS_H
#define SOMEOS_SWIFT_ARGUMENTS_H

/* How many words there are, the program's name included; 0 when the kernel gave none. */
long program_argument_count(void);

/* Word `index`, ended by a NUL; NULL from program_argument_count() on. Lives as long as the program. */
const unsigned char *_Nullable program_argument(long index);

#endif
