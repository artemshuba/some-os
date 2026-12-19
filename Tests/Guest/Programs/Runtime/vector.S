// Checks the registers, the stack pointer and the record a box starts with when its parent gives it
// words (Kernel/Support/Box/BoxArguments.swift), before any runtime has touched them.
//
// Its parent starts it with OWN_WORD in x0, and with the words `vector`, an empty one and `two words`,
// or with none. It exits with 0 when every check passed, with WITHOUT_WORDS when both registers of the
// words were zero, or with the number of the first check that failed:
//
// 1. x0 holds the program's own word, whether or not there are words;
// 2. x1 holds the count, and x2 the list's address when there is a list;
// 3. the stack pointer is a multiple of 16 and the list's address;
// 4. each pointer names its word, and the list's other entries are null;
// 5. the words' bytes, their terminators and the zeroes after them;
// 6. the record is the same after the stack below it was used.

// Part of the parent's side: `ArgumentsDemonstration.vectorWord` and `vectorWords`.
    .equ    OWN_WORD, 0x5157
    .equ    WORD_COUNT, 3

// The record: ten pointers, then the words' bytes.
    .equ    POINTER_COUNT, 10
    .equ    STRINGS_OFFSET, 80
    .equ    STRING_BYTE_COUNT, 96
    .equ    SECOND_WORD_OFFSET, 7
    .equ    THIRD_WORD_OFFSET, 8

// The status of a box that was started without words, above every check's number.
    .equ    WITHOUT_WORDS, 100

// How much of the stack the last check dirties.
    .equ    SCRATCH_BYTE_COUNT, 256

#include "Trap.h"

// Exits with \check unless the comparison before it was equal.
    .macro  require check
    mov     x20, #\check
    b.ne    exit
    .endm

    .section .text.start, "ax"
    .global _start
    .type   _start, %function
_start:
    mov     x9, #OWN_WORD
    cmp     x0, x9
    require 1

    // Without words both registers are zero, and there is nothing more to check.
    orr     x9, x1, x2
    mov     x20, #WITHOUT_WORDS
    cbz     x9, exit

    cmp     x1, #WORD_COUNT
    require 2

    mov     x9, sp
    tst     x9, #15
    require 3
    cmp     x9, x2
    require 3

    mov     x19, x2
    mov     x21, #0

// The record's content, checked twice: x19 holds its address and x21 which time it is.
check_record:
    add     x10, x19, #STRINGS_OFFSET
    ldr     x9, [x19]
    cmp     x9, x10
    require 4
    add     x11, x10, #SECOND_WORD_OFFSET
    ldr     x9, [x19, #8]
    cmp     x9, x11
    require 4
    add     x11, x10, #THIRD_WORD_OFFSET
    ldr     x9, [x19, #16]
    cmp     x9, x11
    require 4

    mov     x12, #WORD_COUNT
1:  ldr     x9, [x19, x12, lsl #3]
    cmp     x9, #0
    require 4
    add     x12, x12, #1
    cmp     x12, #POINTER_COUNT
    b.ne    1b

    adr     x11, strings
    mov     x12, #0
2:  ldrb    w9, [x10, x12]
    ldrb    w13, [x11, x12]
    cmp     w9, w13
    require 5
    add     x12, x12, #1
    cmp     x12, #STRING_BYTE_COUNT
    b.ne    2b

    // The second time round everything held.
    mov     x20, #0
    cbnz    x21, exit

    // Fill the stack right below the record with ones, as a deep call would.
    mov     x21, #1
    mov     x9, #-1
    mov     x12, #SCRATCH_BYTE_COUNT
3:  stp     x9, x9, [sp, #-16]!
    subs    x12, x12, #16
    b.ne    3b
    add     sp, sp, #SCRATCH_BYTE_COUNT
    b       check_record

exit:
    mov     x0, x20
    mov     x8, #TRAP_CALL_EXIT
    svc     #0

// What the record's string bytes must be, all of them.
strings:
    .asciz  "vector"
    .asciz  ""
    .asciz  "two words"
    .zero   STRING_BYTE_COUNT - (. - strings)
