/*
 * The operating system functions picolibc calls (doc/os.md, "Operating System Interfaces used by
 * Picolibc"), over the trap interface. Only those the bundled programs reach are here: `_exit` and
 * `sbrk`. A program that needs another fails to link, which names it.
 */

#include <errno.h>
#include <stdint.h>
#include <unistd.h>

#include "Trap.h"
#include "console.h"

/* The page, the unit the kernel's heap grows by. */
#define PAGE_SIZE 4096UL

/* Where the heap starts, the program break malloc sees, and the end of the pages the kernel has
 * mapped. All three are zero until the first call asks the kernel where the heap starts. */
static uintptr_t heap_start;
static uintptr_t program_break;
static uintptr_t mapped_end;

void _exit(int status) {
    console_flush();
    trap_exit(status);
}

/* Moves the program break by `increment` bytes and returns where it was. Growing past the mapped
 * pages asks the kernel for the pages missing; shrinking keeps them mapped, since the kernel's heap
 * never shrinks. */
void *sbrk(intptr_t increment) {
    if (heap_start == 0) {
        long start = trap_grow_heap(0);

        if (start < 0) {
            errno = ENOMEM;
            return (void *)-1;
        }

        heap_start = program_break = mapped_end = (uintptr_t)start;
    }

    uintptr_t previous = program_break;

    if (increment < 0) {
        /* The size, computed unsigned: negating the most negative increment would overflow. */
        uintptr_t decrement = 0 - (uintptr_t)increment;

        if (decrement > program_break - heap_start) {
            errno = ENOMEM;
            return (void *)-1;
        }

        program_break -= decrement;
        return (void *)previous;
    }

    uintptr_t room = mapped_end - program_break;

    if ((uintptr_t)increment > room) {
        uintptr_t missing = (uintptr_t)increment - room;
        long end = trap_grow_heap((missing + PAGE_SIZE - 1) / PAGE_SIZE);

        if (end < 0) {
            errno = ENOMEM;
            return (void *)-1;
        }

        mapped_end = (uintptr_t)end;
    }

    program_break += (uintptr_t)increment;
    return (void *)previous;
}
