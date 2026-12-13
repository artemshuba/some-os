#!/bin/sh
# Checks QEMU's exception log of a boot test: which exceptions the kernel took.
#
# Usage: check-exception-log.sh --expect power-off|none|fault:<name> [--interrupts <n>] <qemu.log>
#
# The log is the one `boot-test.sh` writes with `-d int,guest_errors`. What it must hold:
#
#   power-off     exactly one "Taking exception" line, naming a hypervisor call that QEMU handled
#                 as PSCI: the power-off call of a kernel that passed or panicked. With
#                 `--interrupts <n>` (n from 1 to 9999, only with power-off), that call is the last
#                 of the lines, and the lines before it are at least <n> IRQs, each taken from EL1
#                 to EL1, and nothing else, with one return to EL1 for each IRQ: a kernel that
#                 took its timer's interrupts on the way;
#   fault:<name>  exactly two "Taking exception" lines: the first names the exception <name> in
#                 QEMU's words ("Breakpoint", "Data Abort"), the second is that power-off call: a
#                 kernel that faulted on purpose and reported the fault through `panic`. With
#                 `--interrupts <n>`, the fault and the call are the last two of the lines, and the
#                 lines before them are IRQs as for power-off: a kernel that faulted on purpose
#                 after its timer started;
#   none          an empty log, so no "Taking exception" line and no guest error at all: a kernel
#                 that halted on purpose, and did not hang because it faulted.
#
# No line may report a PL011 guest error. With power-off, no line may report a data abort or an
# undefined instruction either: such a fault would have panicked, so it means the kernel is lost.
#
# Prints one result line, "EXCEPTION LOG: clean" or "EXCEPTION LOG: <what is wrong>", and exits 0
# only when the log is clean.

set -u

# The log is read as bytes, whatever the caller's locale.
LC_ALL=C
export LC_ALL

# MARK: - Constants

# The line QEMU writes for every exception the CPU takes (QEMU 11.1.4 target/arm/helper.c,
# arm_log_exception).
EXCEPTION_LINE='^Taking exception'

# The name QEMU gives an IRQ (QEMU 11.1.4 target/arm/helper.c, arm_log_exception,
# excnames[EXCP_IRQ]; observed as "Taking exception 5 [IRQ] on CPU 0").
INTERRUPT='[IRQ]'

# The line QEMU writes right after an exception's first line when the kernel takes it from its own
# level (QEMU 11.1.4 target/arm/helper.c, arm_cpu_do_interrupt_aarch64; observed after every IRQ
# the kernel takes).
FROM_KERNEL_TO_KERNEL='...from EL1 to EL1'

# The start of the line QEMU writes when the kernel returns from an exception to its own level,
# followed by the address it returns to (QEMU 11.1.4 target/arm/tcg/helper-a64.c,
# HELPER(exception_return); observed as "Exception return from AArch64 EL1 to AArch64 EL1 PC
# 0x402049c0" after every IRQ the kernel serves).
RETURN_TO_KERNEL='Exception return from AArch64 EL1 to AArch64 EL1 PC '

# The most digits `--interrupts` may have, so the count stays far inside the shell's arithmetic.
MAX_INTERRUPT_DIGITS=4

# The name QEMU gives an HVC exception (QEMU 11.1.4 target/arm/helper.c, arm_log_exception,
# excnames[EXCP_HVC]).
HYPERVISOR_CALL='[Hypervisor Call]'

# What QEMU adds when it serves the call as PSCI instead of passing it to EL2
# (QEMU 11.1.4 target/arm/helper.c, arm_cpu_do_interrupt).
HANDLED_AS_PSCI='...handled as PSCI call'

# Words that mark a misused device: a PL011 guest error. Forbidden in every mode.
GUEST_ERROR_PATTERN='PL011'

# Words that mark a fault: a data abort, an undefined instruction. Forbidden with power-off; with
# fault:<name> the two exception lines are checked by name instead.
FAULT_PATTERN='Data Abort|Undefined Instruction'

# How many lines of a failing log are printed. A kernel that faults with no vectors takes the same
# exception over and over until the timeout, and its log can run to millions of lines.
SHOWN_LOG_LINES=40

# MARK: - Check

usage() {
    echo "usage: $0 --expect power-off|none|fault:<name> [--interrupts <n>] <qemu.log>" >&2
    exit 2
}

# The fewest IRQs that must precede the power-off; empty when the log may hold no IRQ.
minimum_interrupts=''

case $# in
    3) [ "$1" = --expect ] || usage ;;
    5) [ "$1" = --expect ] && [ "$3" = --interrupts ] || usage; minimum_interrupts="$4" ;;
    *) usage ;;
esac
expected="$2"
log="${5:-$3}"

if [ $# -eq 5 ]; then
    case "$minimum_interrupts" in
        '' | *[!0-9]* | 0*) usage ;;
    esac
    [ "${#minimum_interrupts}" -le "$MAX_INTERRUPT_DIGITS" ] || usage
    case "$expected" in
        power-off | fault:?*) ;;
        *) usage ;;
    esac
fi

# The exception a fault:<name> log must start with; empty in the other modes.
expected_fault=''

case "$expected" in
    power-off | none) ;;
    fault:?*) expected_fault="${expected#fault:}" ;;
    *) usage ;;
esac

if [ ! -f "$log" ]; then
    echo "EXCEPTION LOG: no log at $log"
    exit 1
fi

fail() {
    echo "EXCEPTION LOG: $1"
    echo "--- $log (first $SHOWN_LOG_LINES lines)"
    head -n "$SHOWN_LOG_LINES" "$log"
    echo "---"
    exit 1
}

exception_count=$(grep -c "$EXCEPTION_LINE" "$log")

# The "Taking exception" line number $1 of the log, counting from 1.
exception_line() {
    grep "$EXCEPTION_LINE" "$log" | sed -n "$1p"
}

# Checks a log of IRQs and then $1 more exceptions, the last of them the power-off's call: every
# exception before those is an IRQ taken from EL1 to EL1, there are at least $minimum_interrupts of
# them, and each returned. The caller checks the exceptions between the IRQs and the call.
check_interrupts() {
    trailing=$1
    [ "$exception_count" -ge "$trailing" ] ||
        fail "expected at least $trailing exception(s) after the IRQs, found $exception_count"
    exception_line "$exception_count" | grep -qF "$HYPERVISOR_CALL" ||
        fail "the last exception is not a hypervisor call"

    leading=$((exception_count - trailing))
    interrupt_count=$(grep "$EXCEPTION_LINE" "$log" | head -n "$leading" | grep -cF "$INTERRUPT")
    other_count=$((leading - interrupt_count))
    [ "$other_count" -eq 0 ] || fail "found $other_count exception(s) other than IRQs before the power-off"
    [ "$interrupt_count" -ge "$minimum_interrupts" ] ||
        fail "expected at least $minimum_interrupts IRQs before the power-off, found $interrupt_count"

    # Count the IRQ lines among the leading exceptions that the next line says were taken from the
    # kernel's own level.
    from_kernel_count=$(awk -v exception="$EXCEPTION_LINE" -v interrupt="$INTERRUPT" \
        -v from_kernel="$FROM_KERNEL_TO_KERNEL" -v leading="$leading" '
        after_interrupt && $0 == from_kernel { count++ }
        $0 ~ exception { seen++ }
        { after_interrupt = $0 ~ exception && index($0, interrupt) > 0 && seen <= leading }
        END { print count + 0 }
    ' "$log")
    [ "$from_kernel_count" -eq "$interrupt_count" ] ||
        fail "$((interrupt_count - from_kernel_count)) IRQ(s) were not taken from EL1 to EL1"

    # Every IRQ must end in a return to the kernel's own level; a fault and the power-off's call
    # have none.
    return_count=$(awk -v prefix="$RETURN_TO_KERNEL" '
        index($0, prefix) == 1 { count++ }
        END { print count + 0 }
    ' "$log")
    [ "$return_count" -eq "$interrupt_count" ] ||
        fail "expected $interrupt_count returns from EL1 to EL1, one per IRQ, found $return_count"
}

if [ "$expected" = none ]; then
    [ "$exception_count" -eq 0 ] || fail "expected no exception, found $exception_count"
    [ ! -s "$log" ] || fail "expected an empty log"
elif [ "$expected" = power-off ]; then
    if [ -n "$minimum_interrupts" ]; then
        check_interrupts 1
    else
        [ "$exception_count" -eq 1 ] || fail "expected exactly one exception, found $exception_count"
        exception_line 1 | grep -qF "$HYPERVISOR_CALL" || fail "the one exception is not a hypervisor call"
    fi
    grep -qxF "$HANDLED_AS_PSCI" "$log" || fail "the hypervisor call was not handled as PSCI"
    if grep -qE "$FAULT_PATTERN" "$log"; then
        fail "the log reports a fault"
    fi
elif [ -n "$minimum_interrupts" ]; then
    check_interrupts 2
    exception_line $((exception_count - 1)) | grep -qF "[$expected_fault]" ||
        fail "the exception after the IRQs is not [$expected_fault]"
    grep -qxF "$HANDLED_AS_PSCI" "$log" || fail "the hypervisor call was not handled as PSCI"
else
    [ "$exception_count" -eq 2 ] || fail "expected exactly two exceptions, found $exception_count"
    exception_line 1 | grep -qF "[$expected_fault]" || fail "the first exception is not [$expected_fault]"
    exception_line 2 | grep -qF "$HYPERVISOR_CALL" || fail "the second exception is not a hypervisor call"
    grep -qxF "$HANDLED_AS_PSCI" "$log" || fail "the hypervisor call was not handled as PSCI"
fi

if grep -qE "$GUEST_ERROR_PATTERN" "$log"; then
    fail "the log reports a PL011 guest error"
fi

echo "EXCEPTION LOG: clean"
