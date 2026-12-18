/*
 * A C program on the C library: it sieves the primes below 1000 into memory from malloc, writes
 * them on one long line with printf, shuffles them and sorts them back with qsort, and copies and
 * measures a string with memcpy and strlen. A line says how many primes there are and how many of
 * the four checks passed, the fourth being that its constructor ran before main; the status is 0
 * only if all did. Last, its exit handler writes a line with no line end, which only `_exit`'s
 * flush of the console delivers.
 *
 * The long line is longer than the kernel's console channel holds, so the channel fills and drains
 * while it is written, and the line must still arrive whole.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The primes are those below this. */
#define LIMIT 1000

/* A block of many pages, so that malloc grows the heap by more than a page in one sbrk. */
#define LARGE_BLOCK (64 * 1024)

/* The step of the shuffle: a linear congruential generator's multiplier and increment (Numerical
 * Recipes' values), which only has to mix the order. */
#define SHUFFLE_MULTIPLIER 1664525u
#define SHUFFLE_INCREMENT 1013904223u

/* How many checks there are; the status is 0 only if all pass. */
#define CHECK_COUNT 4

/* Set by the constructor, before main. Volatile, so the compiler cannot run the constructor itself
 * and fold its store into the initial value. */
static volatile int constructed;

__attribute__((constructor)) static void construct(void) {
    constructed = 1;
}

static void say_goodbye(void) {
    printf("the exit handler ran, unflushed");
}

static int compare_ints(const void *left, const void *right) {
    int a = *(const int *)left;
    int b = *(const int *)right;
    return (a > b) - (a < b);
}

/* Fills `primes` with the primes below LIMIT, lowest first; returns how many there are. */
static int sieve(int *primes) {
    char *composite = calloc(LIMIT, 1);
    int count = 0;

    if (composite == NULL) {
        return 0;
    }

    for (int number = 2; number < LIMIT; number += 1) {
        if (composite[number]) {
            continue;
        }

        primes[count] = number;
        count += 1;

        for (int multiple = number * number; multiple < LIMIT; multiple += number) {
            composite[multiple] = 1;
        }
    }

    free(composite);
    return count;
}

/* Whether a shuffled copy of `primes` sorts back into them with qsort. */
static int sorts_back(const int *primes, int count) {
    int *copy = malloc(sizeof *copy * (size_t)count);
    unsigned state = 1;

    if (copy == NULL) {
        return 0;
    }

    memcpy(copy, primes, sizeof *copy * (size_t)count);

    for (int index = count - 1; index > 0; index -= 1) {
        state = state * SHUFFLE_MULTIPLIER + SHUFFLE_INCREMENT;
        int other = (int)(state % (unsigned)(index + 1));
        int swapped = copy[index];
        copy[index] = copy[other];
        copy[other] = swapped;
    }

    qsort(copy, (size_t)count, sizeof *copy, compare_ints);
    int same = memcmp(copy, primes, sizeof *copy * (size_t)count) == 0;
    free(copy);
    return same;
}

/* Whether a string survives memcpy into a large block, with strlen's length. */
static int copies_a_string(void) {
    static const char text[] = "a string copied into a block from malloc";
    char *block = malloc(LARGE_BLOCK);

    if (block == NULL) {
        return 0;
    }

    memcpy(block + LARGE_BLOCK - sizeof text, text, sizeof text);
    int same = strlen(block + LARGE_BLOCK - sizeof text) == sizeof text - 1
        && strcmp(block + LARGE_BLOCK - sizeof text, text) == 0;
    free(block);
    return same;
}

int main(void) {
    int *primes = malloc(sizeof *primes * LIMIT);

    if (primes == NULL) {
        return 1;
    }

    atexit(say_goodbye);
    int count = sieve(primes);

    for (int index = 0; index < count; index += 1) {
        printf(index == 0 ? "%d" : " %d", primes[index]);
    }

    printf("\n");

    int checks = constructed + (count > 0) + sorts_back(primes, count) + copies_a_string();
    printf("%d primes below %d, sorted, %d checks passed\n", count, LIMIT, checks);
    free(primes);
    return checks == CHECK_COUNT ? 0 : 2;
}
