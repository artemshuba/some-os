/*
 * The trap interface as a program in a box sees it: `svc #0`, the call's number in x8, its
 * arguments in x0 to x5, the result in x0, a refusal as its code negated.
 *
 * Plain macros, so assembly and C include the same file. The kernel's side is
 * Kernel/Support/Box/TrapCall.swift and TrapError.swift; the host test TrapHeaderTests reads this
 * file and fails when a number here differs from theirs.
 */

#ifndef SWIFTOS_TRAP_H
#define SWIFTOS_TRAP_H

/* The calls: TrapCall.Number. */
#define TRAP_CALL_WRITE 1
#define TRAP_CALL_EXIT 2

/* The refusals: TrapError. x0 holds the code negated. */
#define TRAP_ERROR_UNKNOWN_CALL 1
#define TRAP_ERROR_BAD_HANDLE 2
#define TRAP_ERROR_BAD_ADDRESS 3
#define TRAP_ERROR_NO_MEMORY 4

#endif
