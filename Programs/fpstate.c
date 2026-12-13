/*
 * A box that sets the registers it shares with the kernel, FPCR, FPSR and TPIDR_EL0, to values the
 * kernel never uses, then spins through rounds long enough for the timer to take the CPU from it,
 * makes a call in each, and checks after each that the three still hold its values. Meanwhile its
 * parent checks that the kernel's own values never changed (SharedRegisterDemonstration).
 *
 * It exits with 0, or with the number of the first register that lost its value.
 */

#include "Trap.h"

/* The handle the boot hands the box its console under. */
#define CONSOLE_HANDLE 1

/* FPCR: rounding toward zero (RMode, bits 23:22, 0b11), flush-to-zero (FZ, bit 24) and default NaN
 * (DN, bit 25); the kernel runs with all three clear (Arm DDI 0487 M.d, C5.2.8). */
#define CONTROL 0x3c00000UL

/* FPSR: the saturation flag (QC, bit 27) and the invalid-operation flag (IOC, bit 0), which nothing
 * in the kernel sets; SharedRegisterDemonstration names the same two (C5.2.9). */
#define STATUS 0x8000001UL

/* TPIDR_EL0: "thread" in ASCII, a word the kernel never writes. */
#define THREAD_WORD 0x746872656164UL

/* How many rounds, and how many turns of the spin loop each takes: some tens of milliseconds under
 * QEMU, several ticks of 10 ms, as for the twins. */
#define ROUND_COUNT 4
#define SPIN_COUNT 0x2000000UL

/* The status for each register that lost the box's value. */
#define LOST_CONTROL 1
#define LOST_STATUS 2
#define LOST_THREAD_WORD 3

static unsigned long read_control(void) {
    unsigned long value;
    __asm__ volatile("mrs %0, fpcr" : "=r"(value));
    return value;
}

static unsigned long read_status(void) {
    unsigned long value;
    __asm__ volatile("mrs %0, fpsr" : "=r"(value));
    return value;
}

static unsigned long read_thread_word(void) {
    unsigned long value;
    __asm__ volatile("mrs %0, tpidr_el0" : "=r"(value));
    return value;
}

/* Turns for a while without touching memory or the floating-point registers. */
static void spin(void) {
    for (unsigned long turn = SPIN_COUNT; turn > 0; turn -= 1) {
        __asm__ volatile("");
    }
}

/* 0 while the three registers hold the box's values, or the status for the first that does not. */
static int lost_register(void) {
    if (read_control() != CONTROL) {
        return LOST_CONTROL;
    }

    if (read_status() != STATUS) {
        return LOST_STATUS;
    }

    return read_thread_word() != THREAD_WORD ? LOST_THREAD_WORD : 0;
}

int main(long argument) {
    static const char line[] = "kept its rounding mode, flags and thread word through calls and ticks\n";
    (void)argument;

    __asm__ volatile("msr fpcr, %0" : : "r"(CONTROL));
    __asm__ volatile("msr fpsr, %0" : : "r"(STATUS));
    __asm__ volatile("msr tpidr_el0, %0" : : "r"(THREAD_WORD));

    for (int round = 0; round < ROUND_COUNT; round += 1) {
        spin();
        trap_grow_heap(0);

        int lost = lost_register();

        if (lost != 0) {
            return lost;
        }
    }

    trap_write(CONSOLE_HANDLE, line, sizeof line - 1);
    return 0;
}
