/*
 * What the heap of a Swift program in a box (heap.swift) needs that Swift cannot say itself: the
 * kernel's call that maps more pages, and the instruction that ends a program for a bad `free`.
 * Swift has no inline assembly, so both are C functions the compiler folds into their callers.
 */

#ifndef SOMEOS_SWIFT_HEAP_H
#define SOMEOS_SWIFT_HEAP_H

#include "Trap.h"

/* Maps `page_count` pages of zeroes at the end of the box's heap; returns the heap's new end, or NULL
 * when the kernel refuses. Zero pages returns the end as it is. */
static inline void *_Nullable heap_grow(unsigned long page_count) {
    long end = trap_grow_heap(page_count);
    return end < 0 ? (void *)0 : (void *)end;
}

/* Ends the program at an undefined instruction. A failed check of Swift's own ends it at a `brk`, so
 * the kernel's report tells a block given back wrongly from memory that ran out. */
__attribute__((noreturn)) static inline void heap_refuse_pointer(void) {
    __asm__ volatile("udf #0");
    __builtin_unreachable();
}

#endif
