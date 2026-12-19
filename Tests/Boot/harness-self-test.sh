#!/bin/sh
# Checks that the boot test and the exception-log check tell every outcome apart, by running them
# against a fake QEMU (`fake-qemu.sh`) that prints chosen bytes and exits or hangs as told. Each
# case is a way the harness could misjudge a run: a panic hidden after the pass marker, in the
# middle of a line or behind a byte that is not UTF-8; a marker that is not a whole line; the wrong
# panic reason; a missing line among several required; a hang caused by a fault; a fault other
# than the expected one, alone or after interrupts; too few interrupts before the power-off, another
# exception among them, one taken from a lower level, or interrupts never returned from; a timeout
# of zero. One case shows that extra QEMU arguments
# reach QEMU as whole words, after the machine flags.
#
# Usage: harness-self-test.sh <work dir>
#
# The work dir must not exist, be empty, or be one this script made before (it holds the marker
# file below); anything else is refused, so a wrong argument cannot delete a source folder.
#
# Every boot runs under a UTF-8 locale, where macOS `tr` stops at an invalid byte, so the harness
# must not depend on the caller's locale. The boots run at the same time, so the cases that
# hang overlap and the whole test takes about as long as one timeout.
#
# Prints one line per case, "HARNESS SELF-TEST: ok <case>" or "HARNESS SELF-TEST: FAIL <case>: ..."
# followed by that run's output, then a summary line, and exits 0 only when every case is ok.

set -u

SYSTEM_NAME=$(sh "$(dirname "$0")/../../Tools/system-name.sh") || exit 1

# MARK: - Constants

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
BOOT_TEST="$SELF_DIR/boot-test.sh"
EXCEPTION_LOG_CHECK="$SELF_DIR/check-exception-log.sh"
FAKE_QEMU="$SELF_DIR/fake-qemu.sh"

# The file that marks a work dir as this script's, so a later run may delete it.
WORK_DIR_MARKER=.harness-self-test

# A locale whose character set is UTF-8; macOS ships it.
UTF8_LOCALE=en_US.UTF-8

# Seconds a hanging case runs before the boot test's timeout ends it, and the timeout of the cases
# that exit by themselves.
HANG_TIMEOUT_SECONDS=1
EXIT_TIMEOUT_SECONDS=10

# What the kernel prints, as printf formats with the kernel's \r\n line ends. The texts the boot
# test matches (the pass marker, the panic prefix, the banner's start, the deliberate reason) are
# the ones the Makefile and boot-test.sh use.
BANNER="${SYSTEM_NAME}: running on aarch64 at EL1\r\n"
BANNER_START="${SYSTEM_NAME}: running on"
PASS="${SYSTEM_NAME}: BOOT PASS\r\n"
REASON='deliberate panic for the boot test'
DELIBERATE_PANIC="\r\n${SYSTEM_NAME}: PANIC: $REASON (Core/KernelMain.swift:38)\r\n"
LATE_PANIC="${SYSTEM_NAME}: PANIC: late panic (Core/KernelMain.swift:42)\r\n"

# A second line the deliberately faulting kernel prints, and its start, for the cases that require
# more than one line.
HALF_LINE="${SYSTEM_NAME}: about to read \r\n"
HALF_LINE_START="${SYSTEM_NAME}: about to read"

# Extra QEMU arguments, one with a space and commas in it, and the stretch of QEMU's command line
# they must form, as the fake QEMU reports it: after the last machine flag (the GPU's
# `-device virtio-gpu-device,...`), each a whole word, before the serial port's option.
QEMU_ARG_DEVICE='-device'
QEMU_ARG_LOADER='loader,addr=0x40000000,data=1 2'
QEMU_LAST_MACHINE_FLAG='virtio-gpu-device,xres=640,yres=480'
QEMU_ARGS_IN_PLACE="|$QEMU_LAST_MACHINE_FLAG|$QEMU_ARG_DEVICE|$QEMU_ARG_LOADER|-serial|"

# Exception logs as QEMU writes them with `-d int,guest_errors`: the power-off call, a fault, and a
# guest error with no exception.
PSCI_LOG='Taking exception 11 [Hypervisor Call] on CPU 0\n...from EL1 to EL2\n'
PSCI_LOG="$PSCI_LOG"'...with ESR 0x16/0x5a000000\n...handled as PSCI call\n'
FAULT_LOG='Taking exception 7 [Breakpoint] on CPU 0\n...from EL1 to EL1\n...with ESR 0x3c/0xf2000001\n'

# An IRQ the kernel takes from its own code, then the same IRQ with its return, as QEMU 11.1.4 logs
# them, and an IRQ taken from EL0, where only a box runs.
IRQ_ENTRY_LOG='Taking exception 5 [IRQ] on CPU 0\n...from EL1 to EL1\n...with ESR 0x0/0x38a0000\n'
IRQ_ENTRY_LOG="$IRQ_ENTRY_LOG"'...with SPSR 0x60000345\n...with ELR 0x402049c0\n'
IRQ_ENTRY_LOG="$IRQ_ENTRY_LOG"'...to EL1 PC 0x40204280 PSTATE 0x3c5\n'
IRQ_LOG="$IRQ_ENTRY_LOG"'Exception return from AArch64 EL1 to AArch64 EL1 PC 0x402049c0\n'
IRQ_FROM_EL0_LOG='Taking exception 5 [IRQ] on CPU 0\n...from EL0 to EL1\n...with ESR 0x0/0x38a0000\n'

# A box's life as QEMU 11.1.4 logs it: the kernel enters it, it makes a call, the kernel enters it
# again, and it writes to memory it may not.
BOX_ENTRY_LOG='Exception return from AArch64 EL1 to AArch64 EL0 PC 0x8000000000\n'
BOX_CALL_LOG='Taking exception 2 [SVC] on CPU 0\n...from EL0 to EL1\n...with ESR 0x15/0x56000000\n'
BOX_CALL_LOG="$BOX_CALL_LOG"'...with SPSR 0x0\n...with ELR 0x8000000014\n...to EL1 PC 0x40200c00 PSTATE 0x3c5\n'
BOX_FAULT_LOG='Taking exception 4 [Data Abort] on CPU 0\n...from EL0 to EL1\n...with ESR 0x24/0x9200004f\n'
BOX_FAULT_LOG="$BOX_FAULT_LOG"'...with FAR 0x40210000\n...with SPSR 0x0\n...with ELR 0x8000000004\n'
BOX_LOG="$BOX_ENTRY_LOG$BOX_CALL_LOG$BOX_ENTRY_LOG$IRQ_FROM_EL0_LOG$BOX_ENTRY_LOG$BOX_FAULT_LOG"
BOX_CALL_ON_CORE_1=$(printf '%s' "$BOX_CALL_LOG" | sed 's/on CPU 0/on CPU 1/')

# A typed domain's stack overflow at EL1, which the kernel contained and never returned from; with a
# failed run-time check (FAULT_LOG), the two kinds of contained fault.
DOMAIN_OVERFLOW_LOG='Taking exception 4 [Data Abort] on CPU 0\n...from EL1 to EL1\n...with ESR 0x25/0x96000047\n'
DOMAIN_OVERFLOW_LOG="$DOMAIN_OVERFLOW_LOG"'...with FAR 0x7fc002bff0\n...with SPSR 0x20000345\n'

# A tick that preempts a typed domain: the IRQ returns to the preemption point, which returns to the
# preempted code later; and one whose domain is stopped, so the point never returns.
PREEMPTION_POINT=0x0000000040201190
RETURN_TO_POINT_LOG='Exception return from AArch64 EL1 to AArch64 EL1 PC 0x40201190\n'
PREEMPTED_LOG="$IRQ_ENTRY_LOG$RETURN_TO_POINT_LOG"'Exception return from AArch64 EL1 to AArch64 EL1 PC 0x402049c0\n'
STOPPED_LOG="$IRQ_ENTRY_LOG$RETURN_TO_POINT_LOG"
STRAY_RETURN_LOG='Exception return from AArch64 EL1 to AArch64 EL1 PC 0x40200244\n'

# How many IRQs the interrupt cases require before the power-off.
REQUIRED_INTERRUPTS=3

# The same entries on core 1, the second core: what a machine of two cores logs for it, as
# "Taking exception 5 [IRQ] on CPU 1" (observed with -smp 2 under QEMU 11.1.4).
IRQ_LOG_ON_CORE_1=$(printf '%s' "$IRQ_LOG" | sed 's/on CPU 0/on CPU 1/')
IRQ_ENTRY_LOG_ON_CORE_1=$(printf '%s' "$IRQ_ENTRY_LOG" | sed 's/on CPU 0/on CPU 1/')
FAULT_LOG_ON_CORE_1=$(printf '%s' "$FAULT_LOG" | sed 's/on CPU 0/on CPU 1/')
PSCI_LOG_ON_CORE_1=$(printf '%s' "$PSCI_LOG" | sed 's/on CPU 0/on CPU 1/')

GUEST_ERROR_LOG='Invalid access at addr 0x9001000, size 4, region (null), reason: rejected\n'

# MARK: - Arguments

[ $# -eq 1 ] || { echo "usage: $0 <work dir>" >&2; exit 2; }
work="$1"

if [ -e "$work" ] && [ ! -f "$work/$WORK_DIR_MARKER" ] && [ -n "$(ls -A "$work" 2> /dev/null)" ]; then
    echo "error: $work exists, is not empty and was not made by this script; refusing to use it" >&2
    exit 2
fi
rm -rf "$work"
mkdir -p "$work"
: > "$work/$WORK_DIR_MARKER"
kernel="$work/kernel.elf"
: > "$kernel"
expectations="$work/expectations"
: > "$expectations"

# MARK: - Cases

# Starts one boot test in the background against the fake QEMU, and records what it must give.
#
# boot_case <case> <expected status> <expected text> <serial> <log> <end> [boot-test options...]
boot_case() {
    name="$1"
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$expectations"
    serial="$4"
    log="$5"
    end="$6"
    shift 6

    (
        FAKE_QEMU_SERIAL="$serial" FAKE_QEMU_LOG="$log" FAKE_QEMU_END="$end"
        QEMU="$FAKE_QEMU" LC_ALL="$UTF8_LOCALE"
        export FAKE_QEMU_SERIAL FAKE_QEMU_LOG FAKE_QEMU_END QEMU LC_ALL
        sh "$BOOT_TEST" "$@" "$kernel" "$work/$name"
        echo "$?" > "$work/$name.status"
    ) > "$work/$name.out" 2>&1 &
}

# Runs the exception-log check on a log, and records what it must give. Options after the mode,
# such as `--interrupts <n>`, go to the check between the mode and the log.
#
# log_case <case> <expected status> <expected text> <log file> <mode, as --expect takes it> [options...]
log_case() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$expectations"
    name="$1"
    log="$4"
    mode="$5"
    shift 5

    LC_ALL="$UTF8_LOCALE" sh "$EXCEPTION_LOG_CHECK" --expect "$mode" "$@" "$log" > "$work/$name.out" 2>&1
    echo "$?" > "$work/$name.status"
}

# Writes the printf format $2 to the file $1, for the exception-log cases.
write_log() {
    # shellcheck disable=SC2059
    printf "$2" > "$1"
}

# The boot outcomes. Status 1 is a run whose outcome or requirement is wrong, 2 a usage error.
boot_case pass-is-pass 0 'BOOT TEST: pass (expected pass)' \
    "$BANNER$PASS" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-after-the-pass-marker-is-panic 1 'BOOT TEST: panic (expected pass)' \
    "$BANNER$PASS$LATE_PANIC" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-in-the-middle-of-a-line-is-panic 1 'BOOT TEST: panic (expected pass)' \
    "$BANNER${PASS}late output $LATE_PANIC" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-on-the-marker-line-is-panic 1 'BOOT TEST: panic (expected pass)' \
    "${BANNER}${SYSTEM_NAME}: BOOT PASS$LATE_PANIC" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-after-a-high-byte-is-panic 1 'BOOT TEST: panic (expected pass)' \
    "$BANNER$PASS\377$LATE_PANIC" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-after-a-nul-byte-is-panic 1 'BOOT TEST: panic (expected pass)' \
    "$BANNER$PASS\000$LATE_PANIC" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case marker-inside-a-line-is-no-marker 1 'BOOT TEST: no-marker (expected pass)' \
    "${BANNER}booted: $PASS" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case marker-with-more-text-is-no-marker 1 'BOOT TEST: no-marker (expected pass)' \
    "${BANNER}${SYSTEM_NAME}: BOOT PASSED\r\n" '' 'exit 0' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case qemu-failure-is-qemu-error 1 'BOOT TEST: qemu-error (expected pass)' \
    "$BANNER" '' 'exit 1' --expect pass --timeout "$EXIT_TIMEOUT_SECONDS"

# Extra QEMU arguments. The fake QEMU fails, so the boot test prints QEMU's messages, which list the
# arguments it was given.
boot_case qemu-args-follow-the-machine-flags-as-words 1 "$QEMU_ARGS_IN_PLACE" \
    "$BANNER$PASS" '' 'exit 1' --expect pass --qemu-arg "$QEMU_ARG_DEVICE" --qemu-arg "$QEMU_ARG_LOADER" \
    --timeout "$EXIT_TIMEOUT_SECONDS"

# The panic reason.
boot_case deliberate-panic-passes 0 'BOOT TEST: panic (expected panic)' \
    "$BANNER$DELIBERATE_PANIC" "$PSCI_LOG" 'exit 0' \
    --expect panic --expect-reason "$REASON" --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case two-panics-fail 1 'requirement failed: expected one final panic line' \
    "$BANNER$DELIBERATE_PANIC$LATE_PANIC" "$PSCI_LOG" 'exit 0' \
    --expect panic --expect-reason "$REASON" --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case output-after-panic-fails 1 'requirement failed: expected one final panic line' \
    "$BANNER$DELIBERATE_PANIC$HALF_LINE" "$PSCI_LOG" 'exit 0' \
    --expect panic --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case wrong-panic-reason-fails 1 'requirement failed: the panic reason is "late panic"' \
    "$BANNER\r\n$LATE_PANIC" '' 'exit 0' \
    --expect panic --expect-reason "$REASON" --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-reason-without-location-fails 1 'requirement failed: the panic line has no' \
    "$BANNER\r\n${SYSTEM_NAME}: PANIC: $REASON\r\n" '' 'exit 0' \
    --expect panic --expect-reason "$REASON" --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-reason-with-more-text-fails 1 'requirement failed: the panic reason is' \
    "$BANNER\r\n${SYSTEM_NAME}: PANIC: $REASON, and more (Core/KernelMain.swift:38)\r\n" '' 'exit 0' \
    --expect panic --expect-reason "$REASON" --timeout "$EXIT_TIMEOUT_SECONDS"

# More than one required line start: every one must match.
boot_case two-line-starts-both-present-pass 0 'BOOT TEST: pass (expected pass)' \
    "$BANNER$HALF_LINE$PASS" '' 'exit 0' --expect pass --expect-line-start "$BANNER_START" \
    --expect-line-start "$HALF_LINE_START" --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case second-line-start-missing-fails 1 "requirement failed: no line starts with \"$HALF_LINE_START\"" \
    "$BANNER$PASS" '' 'exit 0' --expect pass --expect-line-start "$BANNER_START" \
    --expect-line-start "$HALF_LINE_START" --timeout "$EXIT_TIMEOUT_SECONDS"

# A rejected line start: none may match, whatever the outcome's other lines.
boot_case rejected-line-start-absent-passes 0 'BOOT TEST: panic (expected panic)' \
    "$BANNER$DELIBERATE_PANIC" '' 'exit 0' \
    --expect panic --expect-reason "$REASON" --reject-line-start "$HALF_LINE_START" --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case rejected-line-start-present-fails 1 "requirement failed: a line starts with \"$HALF_LINE_START\"" \
    "$BANNER$HALF_LINE$DELIBERATE_PANIC" '' 'exit 0' \
    --expect panic --expect-reason "$REASON" --reject-line-start "$HALF_LINE_START" --timeout "$EXIT_TIMEOUT_SECONDS"

# The deliberate hang and the hangs that only look like it.
boot_case deliberate-hang-passes 0 'BOOT TEST: hang (expected hang)' \
    "$BANNER" '' hang --expect hang --expect-line-start "$BANNER_START" --timeout "$HANG_TIMEOUT_SECONDS"
boot_case hang-after-a-fault-boots-as-hang 0 'BOOT TEST: hang (expected hang)' \
    "$BANNER" "$FAULT_LOG" hang \
    --expect hang --expect-line-start "$BANNER_START" --timeout "$HANG_TIMEOUT_SECONDS"
boot_case hang-after-the-pass-marker-fails 1 'requirement failed: a hang must not print the pass marker' \
    "$BANNER$PASS" '' hang --expect hang --expect-line-start "$BANNER_START" --timeout "$HANG_TIMEOUT_SECONDS"
boot_case hang-after-a-hidden-panic-fails 1 'requirement failed: a hang must not print the panic prefix' \
    "$BANNER\377$LATE_PANIC" '' hang \
    --expect hang --expect-line-start "$BANNER_START" --timeout "$HANG_TIMEOUT_SECONDS"
boot_case hang-before-the-banner-fails 1 "requirement failed: no line starts with \"$BANNER_START\"" \
    '' '' hang --expect hang --expect-line-start "$BANNER_START" --timeout "$HANG_TIMEOUT_SECONDS"

# Arguments the boot test refuses.
boot_case timeout-zero-is-refused 2 'error: --timeout must be at least 1 second' \
    "$BANNER$PASS" '' 'exit 0' --expect pass --timeout 0
boot_case empty-panic-reason-is-refused 2 'error: --expect-reason must not be empty' \
    "$BANNER$DELIBERATE_PANIC" '' 'exit 0' --expect panic --expect-reason '' --timeout "$EXIT_TIMEOUT_SECONDS"
boot_case panic-reason-without-expect-panic-is-refused 2 'error: --expect-reason needs --expect panic' \
    "$BANNER$PASS" '' 'exit 0' --expect pass --expect-reason "$REASON" --timeout "$EXIT_TIMEOUT_SECONDS"

wait

# The exception logs: two of the runs above, and logs written here.
log_case deliberate-panic-log-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/deliberate-panic-passes/qemu.log" power-off
log_case deliberate-hang-log-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/deliberate-hang-passes/qemu.log" none
log_case hang-after-a-fault-log-fails 1 'EXCEPTION LOG: expected no exception, found 1' \
    "$work/hang-after-a-fault-boots-as-hang/qemu.log" none

write_log "$work/guest-error.log" "$GUEST_ERROR_LOG"
log_case quiet-log-with-a-guest-error-fails 1 'EXCEPTION LOG: expected an empty log' \
    "$work/guest-error.log" none

write_log "$work/power-off-and-fault.log" "$FAULT_LOG$PSCI_LOG"
log_case power-off-after-a-fault-fails 1 'EXCEPTION LOG: expected exactly one exception, found 2' \
    "$work/power-off-and-fault.log" power-off

# A fault reported through `panic`: the expected fault, then the power-off.
log_case expected-fault-then-power-off-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/power-off-and-fault.log" fault:Breakpoint
log_case other-fault-than-expected-fails 1 'EXCEPTION LOG: the first exception is not [Data Abort]' \
    "$work/power-off-and-fault.log" 'fault:Data Abort'

write_log "$work/fault-only.log" "$FAULT_LOG"
log_case fault-without-power-off-fails 1 'EXCEPTION LOG: expected exactly two exceptions, found 1' \
    "$work/fault-only.log" fault:Breakpoint

write_log "$work/power-off-only.log" "$PSCI_LOG"
log_case power-off-without-the-fault-fails 1 'EXCEPTION LOG: expected exactly two exceptions, found 1' \
    "$work/power-off-only.log" fault:Breakpoint

# Timer interrupts on the way to the power-off: enough IRQs from EL1 and nothing else, then the call.
write_log "$work/interrupts.log" "$IRQ_LOG$IRQ_LOG$IRQ_LOG$IRQ_LOG$PSCI_LOG"
log_case interrupts-then-power-off-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/interrupts.log" power-off --interrupts "$REQUIRED_INTERRUPTS"
log_case interrupts-without-the-option-fail 1 'EXCEPTION LOG: expected exactly one exception, found 5' \
    "$work/interrupts.log" power-off

write_log "$work/too-few-interrupts.log" "$IRQ_LOG$IRQ_LOG$PSCI_LOG"
log_case too-few-interrupts-fail 1 'EXCEPTION LOG: expected at least 3 IRQs before the power-off, found 2' \
    "$work/too-few-interrupts.log" power-off --interrupts "$REQUIRED_INTERRUPTS"

write_log "$work/fault-among-interrupts.log" "$IRQ_LOG$FAULT_LOG$IRQ_LOG$IRQ_LOG$PSCI_LOG"
log_case fault-among-interrupts-fails 1 'EXCEPTION LOG: found 1 exception(s) other than IRQs before the power-off' \
    "$work/fault-among-interrupts.log" power-off --interrupts "$REQUIRED_INTERRUPTS"

write_log "$work/interrupt-from-el0.log" "$IRQ_LOG$IRQ_FROM_EL0_LOG$IRQ_LOG$PSCI_LOG"
log_case interrupt-from-el0-fails 1 'EXCEPTION LOG: found 1 exception(s) from EL0, where no box runs' \
    "$work/interrupt-from-el0.log" power-off --interrupts "$REQUIRED_INTERRUPTS"

write_log "$work/interrupts-without-returns.log" "$IRQ_ENTRY_LOG$IRQ_ENTRY_LOG$IRQ_ENTRY_LOG$PSCI_LOG"
log_case interrupts-without-returns-fail 1 'EXCEPTION LOG: expected 3 returns from EL1 to EL1, one per IRQ, found 0' \
    "$work/interrupts-without-returns.log" power-off --interrupts "$REQUIRED_INTERRUPTS"

write_log "$work/interrupts-only.log" "$IRQ_LOG$IRQ_LOG$IRQ_LOG"
log_case interrupts-without-power-off-fail 1 'EXCEPTION LOG: the last exception is not a hypervisor call' \
    "$work/interrupts-only.log" power-off --interrupts "$REQUIRED_INTERRUPTS"

# A fault after the timer started: IRQs as before, then the fault, then the power-off.
write_log "$work/interrupts-then-fault.log" "$IRQ_LOG$IRQ_LOG$IRQ_LOG$FAULT_LOG$PSCI_LOG"
log_case interrupts-then-fault-then-power-off-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/interrupts-then-fault.log" fault:Breakpoint --interrupts "$REQUIRED_INTERRUPTS"
log_case interrupts-then-other-fault-fail 1 'EXCEPTION LOG: the exception after the IRQs is not [Data Abort]' \
    "$work/interrupts-then-fault.log" 'fault:Data Abort' --interrupts "$REQUIRED_INTERRUPTS"
log_case fault-without-the-interrupts-fails 1 'EXCEPTION LOG: expected at least 3 IRQs before the power-off, found 0' \
    "$work/power-off-and-fault.log" fault:Breakpoint --interrupts "$REQUIRED_INTERRUPTS"
log_case interrupts-with-the-quiet-mode-are-refused 2 'usage:' \
    "$work/interrupts.log" none --interrupts "$REQUIRED_INTERRUPTS"
log_case zero-interrupts-are-refused 2 'usage:' \
    "$work/interrupts.log" power-off --interrupts 0
log_case too-many-interrupt-digits-are-refused 2 'usage:' \
    "$work/interrupts.log" power-off --interrupts 99999999999999999999

# Boxes: their exceptions at EL0 are set aside, and the kernel's are checked as before.
write_log "$work/boxes.log" "$IRQ_LOG$IRQ_LOG$BOX_LOG$IRQ_LOG$PSCI_LOG"
log_case a-boxs-exceptions-are-set-aside 0 'EXCEPTION LOG: clean' \
    "$work/boxes.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --boxes
log_case a-boxs-exceptions-without-the-option-fail 1 'EXCEPTION LOG: found 3 exception(s) from EL0, where no box runs' \
    "$work/boxes.log" power-off --interrupts "$REQUIRED_INTERRUPTS"
log_case boxes-without-a-call-fail 1 "EXCEPTION LOG: expected a box's supervisor calls from EL0, found none" \
    "$work/interrupts.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --boxes
write_log "$work/kernel-fault-among-boxes.log" "$IRQ_LOG$IRQ_LOG$BOX_LOG$IRQ_LOG$FAULT_LOG$PSCI_LOG"
log_case a-kernel-fault-among-boxes-fails 1 'EXCEPTION LOG: found 1 exception(s) other than IRQs before the power-off' \
    "$work/kernel-fault-among-boxes.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --boxes
log_case a-kernel-fault-after-boxes-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/kernel-fault-among-boxes.log" fault:Breakpoint --interrupts "$REQUIRED_INTERRUPTS" --boxes
log_case boxes-with-the-quiet-mode-are-refused 2 'usage:' \
    "$work/boxes.log" none --boxes

# Typed domains: exactly the given number of contained faults at EL1 are set aside.
write_log "$work/domain-faults.log" "$IRQ_LOG$FAULT_LOG$IRQ_LOG$DOMAIN_OVERFLOW_LOG$IRQ_LOG$PSCI_LOG"
log_case a-domains-faults-are-set-aside 0 'EXCEPTION LOG: clean' \
    "$work/domain-faults.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --domain-faults 2
log_case a-domains-faults-without-the-option-fail 1 'EXCEPTION LOG: found 2 exception(s) other than IRQs before the power-off' \
    "$work/domain-faults.log" power-off --interrupts "$REQUIRED_INTERRUPTS"
log_case one-domain-fault-more-fails 1 'EXCEPTION LOG: found 1 exception(s) other than IRQs before the power-off' \
    "$work/domain-faults.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --domain-faults 1
log_case one-domain-fault-fewer-fails 1 'EXCEPTION LOG: expected 3 contained faults of typed domains, found 2' \
    "$work/domain-faults.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --domain-faults 3
write_log "$work/kernel-fault-after-domains.log" "$IRQ_LOG$FAULT_LOG$IRQ_LOG$DOMAIN_OVERFLOW_LOG$IRQ_LOG$FAULT_LOG$PSCI_LOG"
log_case a-kernel-fault-after-domains-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/kernel-fault-after-domains.log" fault:Breakpoint --interrupts "$REQUIRED_INTERRUPTS" --domain-faults 2
log_case domain-faults-with-the-quiet-mode-are-refused 2 'usage:' \
    "$work/domain-faults.log" none --domain-faults 2
log_case zero-domain-faults-are-refused 2 'usage:' \
    "$work/domain-faults.log" power-off --domain-faults 0

# Preemption: one more return per return to the preemption point is allowed, and none is needed.
write_log "$work/preemptions.log" "$IRQ_LOG$PREEMPTED_LOG$IRQ_LOG$STOPPED_LOG$PSCI_LOG"
log_case preemptions-are-counted 0 'EXCEPTION LOG: clean' \
    "$work/preemptions.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --preemption-point "$PREEMPTION_POINT"
log_case preemptions-without-the-option-fail 1 'EXCEPTION LOG: expected 4 returns from EL1 to EL1, one per IRQ, found 5' \
    "$work/preemptions.log" power-off --interrupts "$REQUIRED_INTERRUPTS"
log_case no-preemption-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/interrupts.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --preemption-point "$PREEMPTION_POINT"
write_log "$work/stray-return.log" "$IRQ_LOG$PREEMPTED_LOG$IRQ_LOG$STRAY_RETURN_LOG$PSCI_LOG"
log_case a-return-past-the-preemptions-fails 1 'EXCEPTION LOG: expected 3 to 4 returns from EL1 to EL1' \
    "$work/stray-return.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --preemption-point "$PREEMPTION_POINT"
log_case a-point-without-0x-is-refused 2 'usage:' \
    "$work/preemptions.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --preemption-point 40201190
log_case a-point-without-interrupts-is-refused 2 'usage:' \
    "$work/preemptions.log" power-off --preemption-point "$PREEMPTION_POINT"

# Two cores: the boot core starts the other with one PSCI call, both take IRQs, the other may be
# inside its handler when the power-off stops the machine, and may take one more after it.
write_log "$work/two-cores.log" \
    "$IRQ_LOG$PSCI_LOG$IRQ_LOG_ON_CORE_1$IRQ_LOG$IRQ_LOG_ON_CORE_1$IRQ_LOG$IRQ_ENTRY_LOG_ON_CORE_1$PSCI_LOG$IRQ_ENTRY_LOG_ON_CORE_1"
log_case two-cores-are-clean 0 'EXCEPTION LOG: clean' \
    "$work/two-cores.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2
log_case two-cores-on-one-fail 1 'EXCEPTION LOG: found 1 exception(s) other than IRQs before the power-off' \
    "$work/two-cores.log" power-off --interrupts "$REQUIRED_INTERRUPTS"

# Only the last call can show that the power-off was handled, even when CPU_ON succeeded.
UNHANDLED_CALL='Taking exception 11 [Hypervisor Call] on CPU 0\n...from EL1 to EL2\n'
write_log "$work/unhandled-off.log" "$IRQ_LOG$PSCI_LOG$IRQ_LOG$IRQ_LOG$UNHANDLED_CALL"
log_case a-start-is-no-proof-of-power-off 1 'EXCEPTION LOG: the hypervisor call was not handled as PSCI' \
    "$work/unhandled-off.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2
write_log "$work/unhandled-fault-off.log" "$IRQ_LOG$PSCI_LOG$IRQ_LOG$IRQ_LOG$FAULT_LOG$UNHANDLED_CALL"
log_case a-start-is-no-proof-of-power-off-after-a-fault 1 'EXCEPTION LOG: the hypervisor call was not handled as PSCI' \
    "$work/unhandled-fault-off.log" fault:Breakpoint --interrupts "$REQUIRED_INTERRUPTS" --cores 2

# The only boxes run together are the twins. Switching cores between two runs is insufficient.
BEFORE_TWINS="$IRQ_LOG$PSCI_LOG$IRQ_LOG_ON_CORE_1$IRQ_LOG"
write_log "$work/overlapping.log" "$BEFORE_TWINS$BOX_ENTRY_LOG$BOX_ENTRY_LOG$BOX_CALL_LOG$BOX_CALL_ON_CORE_1$PSCI_LOG"
log_case overlapping-boxes-are-clean 0 'EXCEPTION LOG: clean' \
    "$work/overlapping.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2 --boxes
write_log "$work/serialized.log" "$BEFORE_TWINS$BOX_ENTRY_LOG$BOX_CALL_LOG$BOX_ENTRY_LOG$BOX_CALL_ON_CORE_1$PSCI_LOG"
log_case sequential-boxes-on-two-cores-fail 1 'EXCEPTION LOG: no overlapping runs at EL0' \
    "$work/serialized.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2 --boxes
log_case sequential-foreground-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/serialized.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2 --foreground
log_case overlapping-foreground-fails 1 'EXCEPTION LOG: expected one foreground program at a time' \
    "$work/overlapping.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2 --foreground
write_log "$work/missing-exit.log" "$BEFORE_TWINS$BOX_ENTRY_LOG$BOX_ENTRY_LOG$BOX_CALL_LOG$PSCI_LOG"
log_case an-unmatched-entry-is-not-overlap 1 'EXCEPTION LOG: unbalanced entries and exits at EL0' \
    "$work/missing-exit.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2 --boxes

write_log "$work/two-starts.log" "$IRQ_LOG$PSCI_LOG$PSCI_LOG$IRQ_LOG$IRQ_LOG$PSCI_LOG"
log_case a-start-call-too-many-fails 1 'EXCEPTION LOG: found 1 exception(s) other than IRQs before the power-off' \
    "$work/two-starts.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2
write_log "$work/two-unfinished.log" \
    "$IRQ_LOG$PSCI_LOG$IRQ_LOG$IRQ_LOG$IRQ_ENTRY_LOG_ON_CORE_1$IRQ_ENTRY_LOG_ON_CORE_1$PSCI_LOG"
log_case two-unfinished-irqs-of-one-core-fail 1 'EXCEPTION LOG: expected 4 to 5 returns from EL1 to EL1' \
    "$work/two-unfinished.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2
write_log "$work/own-irq-after-power-off.log" "$IRQ_LOG$IRQ_LOG$IRQ_LOG$PSCI_LOG$IRQ_ENTRY_LOG"
log_case the-power-off-cores-own-irq-after-it-fails 1 'EXCEPTION LOG: the last exception is not a hypervisor call' \
    "$work/own-irq-after-power-off.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 2

# A fault on the second core, reported and powered off from there, while the boot core ticks on.
write_log "$work/fault-on-core-1.log" \
    "$IRQ_LOG$PSCI_LOG$IRQ_LOG_ON_CORE_1$IRQ_LOG$FAULT_LOG_ON_CORE_1$IRQ_LOG$IRQ_LOG$PSCI_LOG_ON_CORE_1"
log_case a-fault-on-core-1-is-clean 0 'EXCEPTION LOG: clean' \
    "$work/fault-on-core-1.log" fault:Breakpoint --interrupts "$REQUIRED_INTERRUPTS" --cores 2
log_case another-fault-on-core-1-fails 1 'EXCEPTION LOG: the exception after the IRQs is not [Data Abort]' \
    "$work/fault-on-core-1.log" fault:Data\ Abort --interrupts "$REQUIRED_INTERRUPTS" --cores 2
log_case nine-cores-are-refused 2 'usage:' \
    "$work/two-cores.log" power-off --interrupts "$REQUIRED_INTERRUPTS" --cores 9

# MARK: - Report

failures=0
cases=0
tab=$(printf '\t')

while IFS="$tab" read -r name expected_status expected_text; do
    cases=$((cases + 1))
    status=$(cat "$work/$name.status" 2> /dev/null || echo none)

    if [ "$status" = "$expected_status" ] && grep -qF -e "$expected_text" "$work/$name.out"; then
        echo "HARNESS SELF-TEST: ok $name"
    else
        failures=$((failures + 1))
        printf 'HARNESS SELF-TEST: FAIL %s: expected exit %s and "%s", got exit %s:\n' \
            "$name" "$expected_status" "$expected_text" "$status"
        sed 's/^/    /' "$work/$name.out"
    fi
done < "$expectations"

if [ "$failures" -eq 0 ]; then
    echo "HARNESS SELF-TEST: passed, $cases cases"
else
    echo "HARNESS SELF-TEST: $failures of $cases cases failed"
    exit 1
fi
