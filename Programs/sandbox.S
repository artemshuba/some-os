// A box that asks for what it was not given, and checks that each request is refused.
//
// Its parent hands it one capability, a console at handle 1, and starts it with an address of the
// kernel's in x0 (BundledProgram.argument). It asks for:
//
// 1. a write to handle 7, which it was never granted, and to handle 0, which names nothing:
//    refused with badHandle;
// 2. a write from the kernel's memory, which would copy the kernel's bytes to the console:
//    refused with badAddress;
// 3. a write from a buffer that starts in its code page and runs past its end, where nothing is
//    mapped: refused with badAddress;
// 4. call 99, which does not exist: refused with unknownCall.
//
// After each refusal it writes a line that says so. It exits with 0 when all four were refused,
// or with the number of the first that was not.

#include "Trap.h"

// The handle the parent hands the console under.
    .equ    CONSOLE_HANDLE, 1

// Handles the box was never given: one past its table, and zero, which never names anything.
    .equ    UNGRANTED_HANDLE, 7
    .equ    NO_HANDLE, 0

// How many of the kernel's bytes the second request asks for.
    .equ    KERNEL_BYTE_COUNT, 16

// The third request's buffer: its last 8 bytes in the code page, and 8 bytes past it.
    .equ    PAGE_SIZE, 4096
    .equ    OVERHANG, 8

// A call number no version of the interface has.
    .equ    NO_SUCH_CALL, 99

// Writes the line between \start and \end to the console, and exits with \check unless all of it
// was written.
    .macro  say start, end, check
    mov     x0, #CONSOLE_HANDLE
    adr     x1, \start
    mov     x2, #(\end - \start)
    mov     x8, #TRAP_CALL_WRITE
    svc     #0
    cmp     x0, #(\end - \start)
    mov     x0, #\check
    b.ne    exit
    .endm

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    mov     x19, x0

    // 1. Handles it was never given.
    mov     x0, #UNGRANTED_HANDLE
    adr     x1, handle_line
    mov     x2, #(handle_line_end - handle_line)
    mov     x8, #TRAP_CALL_WRITE
    svc     #0
    cmn     x0, #TRAP_ERROR_BAD_HANDLE
    mov     x0, #1
    b.ne    exit
    mov     x0, #NO_HANDLE
    svc     #0
    cmn     x0, #TRAP_ERROR_BAD_HANDLE
    mov     x0, #1
    b.ne    exit
    say     handle_line, handle_line_end, 1

    // 2. The kernel's memory as a buffer.
    mov     x0, #CONSOLE_HANDLE
    mov     x1, x19
    mov     x2, #KERNEL_BYTE_COUNT
    mov     x8, #TRAP_CALL_WRITE
    svc     #0
    cmn     x0, #TRAP_ERROR_BAD_ADDRESS
    mov     x0, #2
    b.ne    exit
    say     kernel_line, kernel_line_end, 2

    // 3. A buffer that runs off the end of the box's code.
    mov     x0, #CONSOLE_HANDLE
    adr     x1, _start
    add     x1, x1, #(PAGE_SIZE - OVERHANG)
    mov     x2, #(2 * OVERHANG)
    mov     x8, #TRAP_CALL_WRITE
    svc     #0
    cmn     x0, #TRAP_ERROR_BAD_ADDRESS
    mov     x0, #3
    b.ne    exit
    say     unmapped_line, unmapped_line_end, 3

    // 4. A call that does not exist.
    mov     x8, #NO_SUCH_CALL
    svc     #0
    cmn     x0, #TRAP_ERROR_UNKNOWN_CALL
    mov     x0, #4
    b.ne    exit
    say     call_line, call_line_end, 4

    mov     x0, #0

exit:
    mov     x8, #TRAP_CALL_EXIT
    svc     #0
    brk     #0
    .size   _start, . - _start

handle_line:
    .ascii  "handle 7 refused, as it was never granted\n"
handle_line_end:
kernel_line:
    .ascii  "kernel memory refused as a buffer\n"
kernel_line_end:
unmapped_line:
    .ascii  "a buffer past the end of the box refused\n"
unmapped_line_end:
call_line:
    .ascii  "call 99 refused, as there is none\n"
call_line_end:
