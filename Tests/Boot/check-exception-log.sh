#!/bin/sh
# Checks QEMU's exception log of a boot test: which exceptions the kernel took.
#
# Usage: check-exception-log.sh --expect power-off|none|fault:<name> [--interrupts <n>] [--boxes|--foreground]
#                                [--domain-faults <n>] [--preemption-point <address>] [--cores <n>]
#                                <qemu.log>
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
# On several cores the twins must overlap: a second entry to EL0 before the first exit, with
# every entry matched by an exit by the end of the demonstration.
# --foreground requires a single active EL0 application, including on SMP.
# Without either flag, any exception from EL0 fails the check.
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
# With `--cores <n>` (n from 1 to 8, 1 without it) the machine has n cores, and the kernel may
# start the n - 1 others. Each "Taking exception" line names its core ("on CPU 1"); QEMU runs the
# cores one at a time on one thread (`-accel tcg,thread=single`), so the lines that follow an
# exception's first line are that exception's. The rules with `--interrupts` then read so: the
# power-off's call is the last exception of the core that made it, and another core may still take
# IRQs after it, before the machine stops, which are not looked at; the fault of fault:<name> is
# the last exception of the power-off's core before the call; up to n - 1 hypervisor calls handled
# as PSCI, the calls that start the other cores, may come among the IRQs, on any core; and up to
# n - 1 IRQs may go unreturned, each another core's, which the power-off stopped in its handler.
# The returns name no core, so they are counted over all cores.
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

# The most cores `--cores` may give: the most the kernel takes, `MAX_CORES` in
# Kernel/Arch/aarch64/include/CPUState.h.
MAX_CORES=8

# The names QEMU gives the exceptions a typed domain's contained faults take (QEMU 11.1.4
# target/arm/helper.c, excnames[EXCP_BKPT] and [EXCP_DATA_ABORT]; observed as "Taking exception 7
# [Breakpoint]" for a failed run-time check and "Taking exception 4 [Data Abort]" for a stack
# overflow).
BREAKPOINT='[Breakpoint]'
DATA_ABORT='[Data Abort]'

# MARK: - Check

usage() {
    echo "usage: $0 --expect power-off|none|fault:<name> [--interrupts <n>] [--boxes|--foreground]" >&2
    echo "       [--domain-faults <n>] [--preemption-point <address>] [--cores <n>] <qemu.log>" >&2
    exit 2
}

# What the log must show, as --expect gives it.
expected=''

# The fewest IRQs that must precede the power-off; empty when the log may hold no IRQ.
minimum_interrupts=''

# Foreground sessions serialize programs. The direct twins must still overlap.
boxes=0
foreground=0
domain_faults=''

# The preemption point's address as QEMU writes it, without leading zeros; empty without
# --preemption-point.
preemption_point=''

# How many cores the machine has, as --cores gives it; empty without it, which means one.
cores=''

while [ $# -gt 1 ]; do
    case "$1" in
        --expect) [ $# -gt 2 ] && [ -z "$expected" ] || usage; expected="$2"; shift 2 ;;
        --interrupts) [ $# -gt 2 ] && [ -z "$minimum_interrupts" ] || usage; minimum_interrupts="$2"; shift 2 ;;
        --boxes) [ "$boxes" -eq 0 ] || usage; boxes=1; shift ;;
        --foreground) [ "$boxes" -eq 0 ] || usage; boxes=1; foreground=1; shift ;;
        --domain-faults) [ $# -gt 2 ] && [ -z "$domain_faults" ] || usage; domain_faults="$2"; shift 2 ;;
        --preemption-point) [ $# -gt 2 ] && [ -z "$preemption_point" ] || usage; preemption_point="$2"; shift 2 ;;
        --cores) [ $# -gt 2 ] && [ -z "$cores" ] || usage; cores="$2"; shift 2 ;;
        *) usage ;;
    esac
done

[ $# -eq 1 ] && [ -n "$expected" ] || usage
log="$1"

case "${cores:=1}" in
    [1-9]) [ "$cores" -le "$MAX_CORES" ] || usage ;;
    *) usage ;;
esac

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

    # QEMU logs the return into a box and the exception out of it in execution order under
    # single-threaded TCG. Only the twins run together. Counting here excludes any time their
    # threads spend at EL1, including waits for the kernel lock.
    if [ "$cores" -gt 1 ]; then
        peak=$(awk -v enter="$RETURN_TO_BOX" -v leave="$FROM_BOX_TO_KERNEL" -v cores="$cores" '
            index($0, enter) == 1 { active++; if (active > peak) peak = active }
            $0 == leave { active--; if (active < 0) invalid = 1 }
            END {
                if (invalid || active != 0 || peak > cores) exit 1
                print peak + 0
            }
        ' "$log") || fail "unbalanced entries and exits at EL0"
        if [ "$foreground" -eq 1 ]; then
            [ "$peak" -eq 1 ] || fail "expected one foreground program at a time"
        else
            [ "$peak" -ge 2 ] || fail "no overlapping runs at EL0"
        fi
    fi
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
# exception before those is an IRQ taken from EL1 to EL1, or a call that starts another core, there
# are at least $minimum_interrupts IRQs, and each returned but those other cores were still serving.
# With more than one core, "the last" and "before" are the power-off's core's (see the header). The
# caller checks the exceptions between the IRQs and the call.
check_interrupts() {
    trailing=$1
    [ "$exception_count" -ge "$trailing" ] ||
        fail "expected at least $trailing exception(s) after the IRQs, found $exception_count"

    # One line of numbers about the log up to the power-off, which is its last hypervisor call:
    # the call's line number (0 when there is none), whether an exception after it is not another
    # core's IRQ, the fault's line number in fault mode, the IRQs, those not taken from EL1 to EL1,
    # whether the power-off was handled as PSCI, the other exceptions, the returns and the returns to the
    # preemption point.
    summary=$(awk -v exception="$EXCEPTION_LINE" -v interrupt="$INTERRUPT" -v call="$HYPERVISOR_CALL" \
        -v psci="$HANDLED_AS_PSCI" -v from_kernel="$FROM_KERNEL_TO_KERNEL" -v returned="$RETURN_TO_KERNEL" \
        -v point="$RETURN_TO_KERNEL$preemption_point" -v with_point="${preemption_point:+1}" \
        -v with_fault="$((trailing - 1))" -v allowed_starts="$((cores - 1))" '
        function core(text) { return match(text, / on CPU [0-9]+$/) ? substr(text, RSTART + 8) : "" }
        function handled_as_psci(at,   next_line) {
            for (next_line = at + 1; next_line <= NR && substr(line[next_line], 1, 3) == "..."; next_line++) {
                if (line[next_line] == psci) { return 1 }
            }
            return 0
        }
        { line[NR] = $0 }
        END {
            for (i = 1; i <= NR; i++) {
                if (line[i] ~ exception && index(line[i], call) > 0) { off = i }
            }
            for (i = off + 1; off && i <= NR; i++) {
                if (line[i] ~ exception && (core(line[i]) == core(line[off]) || index(line[i], interrupt) == 0)) {
                    late = 1
                }
            }
            for (i = off - 1; off && with_fault && i >= 1; i--) {
                if (line[i] ~ exception && core(line[i]) == core(line[off])) { fault = i; break }
            }
            for (i = 1; i < off; i++) {
                if (index(line[i], returned) == 1) {
                    returns++
                    if (with_point && line[i] == point) { preemptions++ }
                } else if (line[i] ~ exception && i != fault) {
                    if (index(line[i], interrupt) > 0) {
                        interrupts++
                        if (line[i + 1] != from_kernel) { elsewhere++ }
                    } else if (index(line[i], call) > 0 && handled_as_psci(i) && starts < allowed_starts) {
                        starts++
                    } else {
                        others++
                    }
                }
            }
            print off + 0, late + 0, fault + 0, interrupts + 0, elsewhere + 0, handled_as_psci(off), others + 0, returns + 0, preemptions + 0
        }
    ' "$kernel_log")
    # shellcheck disable=SC2086
    set -- $summary
    power_off_line=$1 late=$2 fault_line=$3 interrupt_count=$4 elsewhere_count=$5 other_count=$7 return_count=$8
    handled=$6 preemption_count=$9

    [ "$power_off_line" -gt 0 ] && [ "$late" -eq 0 ] || fail "the last exception is not a hypervisor call"
    [ "$handled" -eq 1 ] || fail "the hypervisor call was not handled as PSCI"
    [ "$other_count" -eq 0 ] || fail "found $other_count exception(s) other than IRQs before the power-off"
    [ "$interrupt_count" -ge "$minimum_interrupts" ] ||
        fail "expected at least $minimum_interrupts IRQs before the power-off, found $interrupt_count"
    [ "$elsewhere_count" -eq 0 ] || fail "$elsewhere_count IRQ(s) were not taken from EL1 to EL1"

    if [ "$trailing" -eq 2 ]; then
        sed -n "${fault_line}p" "$kernel_log" | grep -qF "[$expected_fault]" ||
            fail "the exception after the IRQs is not [$expected_fault]"
    fi

    # Every IRQ must end in a return to the kernel's own level, but those another core was serving
    # when the machine stopped; a fault and the power-off's call have none. A preempting IRQ
    # returns to the point, and the point returns once more, to the preempted code, unless its
    # domain was stopped.
    unfinished=$((cores - 1))
    fewest=$((interrupt_count > unfinished ? interrupt_count - unfinished : 0))
    most=$((interrupt_count + preemption_count))

    if [ -z "$preemption_point" ] && [ "$cores" -eq 1 ]; then
        [ "$return_count" -eq "$interrupt_count" ] ||
            fail "expected $interrupt_count returns from EL1 to EL1, one per IRQ, found $return_count"
        return
    fi

    [ "$return_count" -ge "$fewest" ] && [ "$return_count" -le "$most" ] ||
        fail "expected $fewest to $most returns from EL1 to EL1, one per IRQ and at most one more per preemption, found $return_count"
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
        grep -qxF "$HANDLED_AS_PSCI" "$kernel_log" || fail "the hypervisor call was not handled as PSCI"
    fi
    if grep -qE "$FAULT_PATTERN" "$kernel_log"; then
        fail "the log reports a fault"
    fi
elif [ -n "$minimum_interrupts" ]; then
    check_interrupts 2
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
