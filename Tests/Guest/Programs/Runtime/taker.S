// Checks the `read` call itself: what it refuses, that a refusal neither waits nor takes any input, how
// much it gives, and how the input ends.
//
// Its parent (InputDemonstration) gives it a console at handle 1, nothing at handle 2 and an input at
// handle 3. Each time it waits for input, the parent delivers the next of these: a line of
// FIRST_BYTE_COUNT bytes, one of SECOND_BYTE_COUNT, a discarded line, and the end. The bytes of a line
// count up from 'a' through PATTERN_PERIOD values, and its last is a line feed.
//
// It exits with 0 when every check passed, or with the number of the first that failed:
//
// 1. a handle that names nothing, or a writer, cannot be read, even for zero bytes;
// 2. an input cannot be written, even with zero bytes;
// 3. a read of zero bytes gives 0 at once and looks at no address;
// 4. a range that overflows, is read-only, or is not mapped to its end is refused before any wait;
// 5. a line arrives across a page boundary;
// 6. one call gives at most READ_LIMIT bytes;
// 7. a refused address takes nothing of the input that waits, and changes nothing in the valid part;
// 8. the rest of the line follows, across the boundary of two mappings;
// 9. a discarded line is a failure of its own;
// 10. the end of the input is 0, again and again.

#include "Trap.h"

    .equ    CONSOLE, 1
    .equ    ABSENT, 2
    .equ    INPUT, 3
    .equ    BEYOND, 4

    .equ    PAGE_SIZE, 4096
    .equ    FIRST_BYTE_COUNT, 17
    .equ    SECOND_BYTE_COUNT, 100
    .equ    READ_LIMIT, 64
    .equ    PATTERN_PERIOD, 26

// How far before the page boundary the split read starts.
    .equ    SPLIT, 8

// Makes the call \number with handle \handle; x1 and x2 are the caller's.
    .macro  call number, handle
    mov     x0, #\handle
    mov     x8, #\number
    svc     #0
    .endm

// Exits with \check unless x0 is \value.
    .macro  expect check, value
    mov     x20, #\check
    cmp     x0, #\value
    b.ne    exit
    .endm

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    adrp    x19, buffer
    add     x19, x19, :lo12:buffer

    // 1. Nothing to read there, whatever the length.
    mov     x1, x19
    mov     x2, #1
    call    TRAP_CALL_READ, 0
    expect  1, -TRAP_ERROR_BAD_HANDLE
    call    TRAP_CALL_READ, CONSOLE
    expect  1, -TRAP_ERROR_BAD_HANDLE
    call    TRAP_CALL_READ, ABSENT
    expect  1, -TRAP_ERROR_BAD_HANDLE
    call    TRAP_CALL_READ, BEYOND
    expect  1, -TRAP_ERROR_BAD_HANDLE
    mov     x2, #0
    call    TRAP_CALL_READ, CONSOLE
    expect  1, -TRAP_ERROR_BAD_HANDLE

    // 2. Nothing to write there.
    call    TRAP_CALL_WRITE, INPUT
    expect  2, -TRAP_ERROR_BAD_HANDLE
    mov     x2, #1
    call    TRAP_CALL_WRITE, INPUT
    expect  2, -TRAP_ERROR_BAD_HANDLE

    // 3. Zero bytes to an address that is not mapped.
    mov     x1, #0
    mov     x2, #0
    call    TRAP_CALL_READ, INPUT
    expect  3, 0

    // 4. Addresses that cannot be written: past the top, the program's code, and past the last page.
    mov     x1, #-8
    mov     x2, #16
    call    TRAP_CALL_READ, INPUT
    expect  4, -TRAP_ERROR_BAD_ADDRESS
    adr     x1, _start
    call    TRAP_CALL_READ, INPUT
    expect  4, -TRAP_ERROR_BAD_ADDRESS
    add     x1, x19, #PAGE_SIZE
    add     x1, x1, #(PAGE_SIZE - SPLIT)
    call    TRAP_CALL_READ, INPUT
    expect  4, -TRAP_ERROR_BAD_ADDRESS
    mov     x1, x19
    mov     x2, #-1
    call    TRAP_CALL_READ, INPUT
    expect  4, -TRAP_ERROR_BAD_ADDRESS

    // 5. The first line, whose first SPLIT bytes end a page.
    add     x1, x19, #(PAGE_SIZE - SPLIT)
    mov     x2, #READ_LIMIT
    call    TRAP_CALL_READ, INPUT
    expect  5, FIRST_BYTE_COUNT
    add     x10, x19, #(PAGE_SIZE - SPLIT)
    mov     x11, #0
    mov     x12, #(FIRST_BYTE_COUNT - 1)
    bl      check_pattern
    ldrb    w9, [x10, x12]
    cmp     w9, #'\n'
    b.ne    exit

    // 6. The start of the second line, though there is room for all of it.
    mov     x1, x19
    mov     x2, #(2 * READ_LIMIT)
    call    TRAP_CALL_READ, INPUT
    expect  6, READ_LIMIT
    mov     x10, x19
    mov     x11, #0
    mov     x12, #READ_LIMIT
    bl      check_pattern

    // 7. The rest waits. Refuse it once, at a range whose first SPLIT bytes are valid.
    add     x1, x19, #PAGE_SIZE
    add     x1, x1, #(PAGE_SIZE - SPLIT)
    mov     x2, #READ_LIMIT
    call    TRAP_CALL_READ, INPUT
    expect  7, -TRAP_ERROR_BAD_ADDRESS
    ldr     x9, [x19, #(2 * PAGE_SIZE - SPLIT)]
    cbnz    x9, exit

    // 8. All of the rest is still there. A page of heap now follows the buffer, with frames of its own.
    mov     x0, #1
    mov     x8, #TRAP_CALL_GROW_HEAP
    svc     #0
    mov     x20, #8
    add     x9, x19, #(3 * PAGE_SIZE)
    cmp     x0, x9
    b.ne    exit
    add     x1, x19, #PAGE_SIZE
    add     x1, x1, #(PAGE_SIZE - SPLIT)
    mov     x2, #READ_LIMIT
    call    TRAP_CALL_READ, INPUT
    expect  8, (SECOND_BYTE_COUNT - READ_LIMIT)
    add     x10, x19, #PAGE_SIZE
    add     x10, x10, #(PAGE_SIZE - SPLIT)
    mov     x11, #(READ_LIMIT % PATTERN_PERIOD)
    mov     x12, #(SECOND_BYTE_COUNT - READ_LIMIT - 1)
    bl      check_pattern
    ldrb    w9, [x10, x12]
    cmp     w9, #'\n'
    b.ne    exit

    // 9. A line that was thrown away.
    call    TRAP_CALL_READ, INPUT
    expect  9, -TRAP_ERROR_LINE_DISCARDED

    // 10. The end.
    call    TRAP_CALL_READ, INPUT
    expect  10, 0
    call    TRAP_CALL_READ, INPUT
    expect  10, 0

    mov     x20, #0

exit:
    mov     x0, x20
    mov     x8, #TRAP_CALL_EXIT
    svc     #0

// Exits with the check in x20 unless the x12 bytes at x10 are the pattern from its position x11 on.
// Changes x9, x11, x13 and x14.
check_pattern:
    mov     x13, #0
1:  add     w14, w11, #'a'
    ldrb    w9, [x10, x13]
    cmp     w9, w14
    b.ne    exit
    add     x11, x11, #1
    cmp     x11, #PATTERN_PERIOD
    csel    x11, xzr, x11, eq
    add     x13, x13, #1
    cmp     x13, x12
    b.ne    1b
    ret

// Two pages, the last of the program: what follows them is not mapped until the heap grows.
    .section .bss
    .balign PAGE_SIZE
buffer:
    .zero   2 * PAGE_SIZE
