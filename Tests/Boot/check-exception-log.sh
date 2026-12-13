#!/bin/sh
# Checks QEMU's exception log of a boot test: which exceptions the kernel took.
#
# Usage: check-exception-log.sh --expect power-off|none|fault:<name> [--interrupts <n>] [--boxes]
#                                [--domain-faults <n>] [--preemption-point <address>] <qemu.log>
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
# The exceptions a box takes at EL0 (its calls, its faults, the interrupts that stop it) are the
# box's, not the kernel's. With `--boxes` there must be at least one, a supervisor call; they and the
# returns to EL0 are set aside, and every rule above is checked on the rest, the kernel's own.
# Without it, any exception from EL0 fails the check.
#
# A typed domain's code runs at EL1, and the kernel contains its failed run-time checks and its stack
# overflows (Kernel/Core/Domains/OwnCode.swift): each is a breakpoint or a data abort taken from EL1
# to EL1, never returned from. With `--domain-faults <n>` (n from 1 to 9999, not with none) there
# must be exactly <n> of them, which are set aside like a box's: the first <n>, as a kernel's own
# fault, if any, ends its boot.
#
# A tick preempts a typed domain's code by returning from the IRQ to the preemption point,
# `arch_preempted` (Kernel/Arch/aarch64/Exceptions/Vectors.S), not to the interrupted instruction;
# the point returns to that instruction later, unless the domain was stopped meanwhile. With
# `--preemption-point <address>` (the point's address, "0x" and up to 16 hexadecimal digits, only
# with `--interrupts`) the returns from EL1 to EL1 number at least one per IRQ and at most one more
# per return to the point; any number of ticks may preempt, none included.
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

# The most hexadecimal digits of `--preemption-point`: a 64-bit address.
MAX_ADDRESS_DIGITS=16

# The line QEMU writes right after an exception's first line when a box takes it at EL0 (QEMU 11.1.4
# target/arm/helper.c, arm_cpu_do_interrupt_aarch64; observed after a box's `svc`).
FROM_BOX_TO_KERNEL='...from EL0 to EL1'

# The start of the line QEMU writes when the kernel enters a box (QEMU 11.1.4
# target/arm/tcg/helper-a64.c, HELPER(exception_return); observed as "Exception return from AArch64
# EL1 to AArch64 EL0 PC 0x8000000014").
RETURN_TO_BOX='Exception return from AArch64 EL1 to AArch64 EL0 PC '

# The name QEMU gives a supervisor call (QEMU 11.1.4 target/arm/helper.c, arm_log_exception,
# excnames[EXCP_SWI]; observed as "Taking exception 2 [SVC] on CPU 0").
SUPERVISOR_CALL='[SVC]'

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

# The names QEMU gives the exceptions a typed domain's contained faults take (QEMU 11.1.4
# target/arm/helper.c, excnames[EXCP_BKPT] and [EXCP_DATA_ABORT]; observed as "Taking exception 7
# [Breakpoint]" for a failed run-time check and "Taking exception 4 [Data Abort]" for a stack
# overflow).
BREAKPOINT='[Breakpoint]'
DATA_ABORT='[Data Abort]'

# MARK: - Check

usage() {
    echo "usage: $0 --expect power-off|none|fault:<name> [--interrupts <n>] [--boxes]" >&2
    echo "       [--domain-faults <n>] [--preemption-point <address>] <qemu.log>" >&2
    exit 2
}

# What the log must show, as --expect gives it.
expected=''

# The fewest IRQs that must precede the power-off; empty when the log may hold no IRQ.
minimum_interrupts=''

# Whether boxes ran: 1 with --boxes, else 0.
boxes=0
domain_faults=''

# The preemption point's address as QEMU writes it, without leading zeros; empty without
# --preemption-point.
preemption_point=''

while [ $# -gt 1 ]; do
    case "$1" in
        --expect) [ $# -gt 2 ] && [ -z "$expected" ] || usage; expected="$2"; shift 2 ;;
        --interrupts) [ $# -gt 2 ] && [ -z "$minimum_interrupts" ] || usage; minimum_interrupts="$2"; shift 2 ;;
        --boxes) [ "$boxes" -eq 0 ] || usage; boxes=1; shift ;;
        --domain-faults) [ $# -gt 2 ] && [ -z "$domain_faults" ] || usage; domain_faults="$2"; shift 2 ;;
        --preemption-point) [ $# -gt 2 ] && [ -z "$preemption_point" ] || usage; preemption_point="$2"; shift 2 ;;
        *) usage ;;
    esac
done

[ $# -eq 1 ] && [ -n "$expected" ] || usage
log="$1"

if [ -n "$minimum_interrupts" ]; then
    case "$minimum_interrupts" in
        '' | *[!0-9]* | 0*) usage ;;
    esac
    [ "${#minimum_interrupts}" -le "$MAX_INTERRUPT_DIGITS" ] || usage
    case "$expected" in
        power-off | fault:?*) ;;
        *) usage ;;
    esac
fi

if [ "$boxes" -eq 1 ]; then
    case "$expected" in
        power-off | fault:?*) ;;
        *) usage ;;
    esac
fi

if [ -n "$domain_faults" ]; then
    case "$domain_faults" in
        '' | *[!0-9]* | 0*) usage ;;
    esac
    [ "${#domain_faults}" -le "$MAX_INTERRUPT_DIGITS" ] && [ "$expected" != none ] || usage
fi

if [ -n "$preemption_point" ]; then
    case "$preemption_point" in
        0x*) ;;
        *) usage ;;
    esac
    digits="${preemption_point#0x}"
    case "$digits" in
        '' | *[!0-9a-f]*) usage ;;
    esac
    [ "${#digits}" -le "$MAX_ADDRESS_DIGITS" ] && [ -n "$minimum_interrupts" ] || usage
    digits=$(printf '%s' "$digits" | sed 's/^0*//')
    [ -n "$digits" ] || usage
    preemption_point="0x$digits"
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

# The box's exceptions: each "Taking exception" line the next line says was taken from EL0, and the
# lines about it that follow, which start with "...". With --domain-faults, the typed domains' too:
# each breakpoint or data abort taken from EL1 to EL1, with the lines that follow it. The kernel's
# log is the rest, without the returns to EL0 either.
kernel_log="$log.kernel"
awk -v exception="$EXCEPTION_LINE" -v from_box="$FROM_BOX_TO_KERNEL" -v to_box="$RETURN_TO_BOX" \
    -v call="$SUPERVISOR_CALL" -v calls="$log.box-calls" -v others="$log.box-others" \
    -v from_kernel="$FROM_KERNEL_TO_KERNEL" -v breakpoint="$BREAKPOINT" -v data_abort="$DATA_ABORT" \
    -v domains="$log.domain-faults" -v with_domains="${domain_faults:-0}" '
    function flush() {
        if (held != "") { print held }
        held = ""
    }
    held != "" && $0 == from_box {
        if (index(held, call) > 0) { print held > calls } else { print held > others }
        held = ""; in_box = 1; next
    }
    held != "" && with_domains && $0 == from_kernel && (index(held, breakpoint) || index(held, data_abort)) &&
        set_aside < with_domains {
        print held > domains; set_aside++
        held = ""; in_box = 1; next
    }
    in_box && substr($0, 1, 3) == "..." { next }
    { in_box = 0; flush() }
    $0 ~ exception { held = $0; next }
    index($0, to_box) == 1 { next }
    { print }
    END { flush() }
' "$log" > "$kernel_log"
box_call_count=$( [ -f "$log.box-calls" ] && grep -c '' "$log.box-calls" || echo 0)
domain_fault_count=$( [ -f "$log.domain-faults" ] && grep -c '' "$log.domain-faults" || echo 0)
box_other_count=$( [ -f "$log.box-others" ] && grep -c '' "$log.box-others" || echo 0)
rm -f "$log.box-calls" "$log.box-others" "$log.domain-faults"

if [ "$boxes" -eq 1 ]; then
    [ "$box_call_count" -ge 1 ] || fail "expected a box's supervisor calls from EL0, found none"
else
    [ $((box_call_count + box_other_count)) -eq 0 ] ||
        fail "found $((box_call_count + box_other_count)) exception(s) from EL0, where no box runs"
fi

if [ -n "$domain_faults" ]; then
    [ "$domain_fault_count" -eq "$domain_faults" ] ||
        fail "expected $domain_faults contained faults of typed domains, found $domain_fault_count"
fi

exception_count=$(grep -c "$EXCEPTION_LINE" "$kernel_log")

# The "Taking exception" line number $1 of the kernel's log, counting from 1.
exception_line() {
    grep "$EXCEPTION_LINE" "$kernel_log" | sed -n "$1p"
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
    interrupt_count=$(grep "$EXCEPTION_LINE" "$kernel_log" | head -n "$leading" | grep -cF "$INTERRUPT")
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
    ' "$kernel_log")
    [ "$from_kernel_count" -eq "$interrupt_count" ] ||
        fail "$((interrupt_count - from_kernel_count)) IRQ(s) were not taken from EL1 to EL1"

    # Every IRQ must end in a return to the kernel's own level; a fault and the power-off's call
    # have none.
    return_count=$(awk -v prefix="$RETURN_TO_KERNEL" '
        index($0, prefix) == 1 { count++ }
        END { print count + 0 }
    ' "$kernel_log")

    if [ -z "$preemption_point" ]; then
        [ "$return_count" -eq "$interrupt_count" ] ||
            fail "expected $interrupt_count returns from EL1 to EL1, one per IRQ, found $return_count"
        return
    fi

    # A preempting IRQ returns to the point, and the point returns once more, to the preempted
    # code, unless its domain was stopped.
    preemption_count=$(grep -cxF "$RETURN_TO_KERNEL$preemption_point" "$kernel_log")
    [ "$return_count" -ge "$interrupt_count" ] && [ "$return_count" -le $((interrupt_count + preemption_count)) ] ||
        fail "expected $interrupt_count to $((interrupt_count + preemption_count)) returns from EL1 to EL1, one per IRQ and at most one more per preemption, found $return_count"
}

if [ "$expected" = none ]; then
    [ "$exception_count" -eq 0 ] || fail "expected no exception, found $exception_count"
    [ ! -s "$kernel_log" ] || fail "expected an empty log"
elif [ "$expected" = power-off ]; then
    if [ -n "$minimum_interrupts" ]; then
        check_interrupts 1
    else
        [ "$exception_count" -eq 1 ] || fail "expected exactly one exception, found $exception_count"
        exception_line 1 | grep -qF "$HYPERVISOR_CALL" || fail "the one exception is not a hypervisor call"
    fi
    grep -qxF "$HANDLED_AS_PSCI" "$kernel_log" || fail "the hypervisor call was not handled as PSCI"
    if grep -qE "$FAULT_PATTERN" "$kernel_log"; then
        fail "the log reports a fault"
    fi
elif [ -n "$minimum_interrupts" ]; then
    check_interrupts 2
    exception_line $((exception_count - 1)) | grep -qF "[$expected_fault]" ||
        fail "the exception after the IRQs is not [$expected_fault]"
    grep -qxF "$HANDLED_AS_PSCI" "$kernel_log" || fail "the hypervisor call was not handled as PSCI"
else
    [ "$exception_count" -eq 2 ] || fail "expected exactly two exceptions, found $exception_count"
    exception_line 1 | grep -qF "[$expected_fault]" || fail "the first exception is not [$expected_fault]"
    exception_line 2 | grep -qF "$HYPERVISOR_CALL" || fail "the second exception is not a hypervisor call"
    grep -qxF "$HANDLED_AS_PSCI" "$kernel_log" || fail "the hypervisor call was not handled as PSCI"
fi

if grep -qE "$GUEST_ERROR_PATTERN" "$kernel_log"; then
    fail "the log reports a PL011 guest error"
fi

echo "EXCEPTION LOG: clean"
