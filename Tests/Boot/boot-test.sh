#!/bin/sh
# Boots a kernel headless in QEMU under a timeout and says how the boot ended.
#
# Usage: boot-test.sh --expect pass|panic|hang [--expect-reason <reason>]
#                     [--expect-line-start <text>]... [--reject-line-start <text>]...
#                     [--qemu-arg <argument>]...
#                     --timeout <seconds> <kernel.elf> <output dir>
#
# The kernel's serial port goes to <output dir>/serial-raw.log, and the same text without carriage
# returns to <output dir>/serial.log. QEMU's log of exceptions and guest errors goes to
# <output dir>/qemu.log, and its own messages to <output dir>/qemu-stderr.log. The run is
# classified as one of:
#
#   hang        the timeout ended QEMU;
#   qemu-error  QEMU exited by itself with a non-zero status;
#   panic       QEMU exited by itself and the panic prefix appears anywhere in the serial output,
#               at the start of a line or not;
#   pass        QEMU exited by itself, a line is exactly the pass marker, and the panic prefix
#               appears nowhere;
#   no-marker   QEMU exited by itself with neither.
#
# A run whose outcome is the expected one must also meet these requirements:
#
#   --expect hang               neither the pass marker nor the panic prefix appears anywhere;
#   --expect panic              the panic prefix starts the last line and occurs only once;
#   --expect-reason <reason>    (only with --expect panic; not empty) the first panic line ends
#                               in " (<file>:<line>)", and its reason, the text between the panic
#                               prefix and that suffix, is exactly <reason>;
#   --expect-line-start <text>  a line starts with <text>. May be given more than once; every one
#                               must match.
#   --reject-line-start <text>  no line starts with <text>. May be given more than once; none may
#                               match.
#
# Each --qemu-arg <argument> is appended to QEMU's command line, in order, after the machine flags,
# as one word. A later `-m` or `-machine` option replaces an earlier one, so this also changes the
# machine; `-device loader,...` writes memory before the CPU starts. An empty value of either
# option is ignored, and neither may contain a line break.
#
# The script prints one result line, "BOOT TEST: <outcome> (expected <expected>) in <seconds>s",
# then a "BOOT TEST: requirement failed: <what>" line for each requirement the run missed, then the
# serial log. When the serial log cannot be converted it prints "BOOT TEST: error: could not convert
# ...; run not classified" instead. It signals no process but the QEMU it started, and leaves none
# running. Its exit status:
#
#   0    the outcome is the expected one and every requirement is met;
#   1    any other outcome, a missed requirement, or a serial log that could not be converted;
#   2    wrong arguments, or no kernel at the path given;
#   130  interrupted (Ctrl-C, TERM or HUP): it ended that QEMU and did not classify the run.
#
# The timeout must be at least one second: `timeout` reads zero as "no limit", and a test without a
# limit could hang forever.
#
# QEMU and QEMU_MACHINE_FLAGS come from the environment; `make` exports its own values. The
# defaults below are the Makefile's, so the script also runs on its own.
#
# The serial output is handled as bytes, whatever the caller's locale: under a UTF-8 locale, macOS
# `tr` stops at the first byte that is not UTF-8, which would cut the log there and hide a panic
# behind it. A log that cannot be converted fails the run.

set -u

SYSTEM_NAME=$(sh "$(dirname "$0")/../../Tools/system-name.sh") || exit 1

LC_ALL=C
export LC_ALL

# MARK: - Constants

# The exact line a kernel prints when its boot test passed: `bootPassMarker` in
# Kernel/Core/Boot/KernelMain.swift. Part of the boot-test interface; change both together.
PASS_MARKER="${SYSTEM_NAME}: BOOT PASS"

# The text a kernel prints when it panics, before the reason: `panicPrefix` in
# Kernel/Core/Panic/Panic.swift. Part of the boot-test interface; change both together. It is
# searched for anywhere in the output, not only at the start of a line: a panic can interrupt a
# line, or follow other output on the same line.
PANIC_PREFIX="${SYSTEM_NAME}: PANIC: "

# Seconds QEMU gets to exit after the timeout's TERM before it is killed.
KILL_GRACE_SECONDS=2

# The exit status of `timeout` when it ended the command: 124 after TERM, 137 (128 + KILL) when
# the command had to be killed (timeout(1) on macOS).
TIMEOUT_STATUS=124
KILLED_STATUS=137

# The exit status of an interrupted run: 128 plus SIGINT's number, as a shell reports Ctrl-C.
INTERRUPTED_STATUS=130

# The timeout program, macOS's own. Without --foreground it runs QEMU in a process group of its
# own, outside the terminal's, so a Ctrl-C reaches only this script, which then ends the timeout.
TIMEOUT_PROGRAM=/usr/bin/timeout

# The Makefile's QEMU_MACHINE_FLAGS, repeated for runs outside `make`; `make lint` checks that the
# two are the same text.
DEFAULT_MACHINE_FLAGS='-machine virt,gic-version=2 -accel tcg,thread=single -cpu cortex-a72 -smp 2 -m 128M -display none -monitor none -global virtio-mmio.force-legacy=false -device virtio-rng-device,max-bytes=4096,period=10 -blockdev driver=null-co,node-name=disk,size=4194304,read-zeroes=on -device virtio-blk-device,drive=disk -device virtio-gpu-device,xres=640,yres=480'

QEMU="${QEMU:-qemu-system-aarch64}"
QEMU_MACHINE_FLAGS="${QEMU_MACHINE_FLAGS:-$DEFAULT_MACHINE_FLAGS}"

# MARK: - Arguments

usage() {
    echo "usage: $0 --expect pass|panic|hang [--expect-reason <reason>]" >&2
    echo "       [--expect-line-start <text>]... [--reject-line-start <text>]..." >&2
    echo "       [--qemu-arg <argument>]..." >&2
    echo "       --timeout <seconds> <kernel.elf> <output dir>" >&2
    exit 2
}

# A line break, which ends each entry of the two lists below.
newline='
'

expected=''
expected_reason=''
expected_reason_given=false
timeout_seconds=''

# The texts lines must start with, and QEMU's extra arguments: each entry followed by a line
# break, empty when there are none.
expected_line_starts=''
rejected_line_starts=''
qemu_args=''

while [ $# -gt 0 ]; do
    case "$1" in
        --expect) [ $# -ge 2 ] || usage; expected="$2"; shift 2 ;;
        --expect-reason)
            [ $# -ge 2 ] || usage
            expected_reason="$2"
            expected_reason_given=true
            shift 2
            ;;
        --expect-line-start)
            [ $# -ge 2 ] || usage
            expected_line_starts="$expected_line_starts$2$newline"
            shift 2
            ;;
        --reject-line-start)
            [ $# -ge 2 ] || usage
            rejected_line_starts="$rejected_line_starts$2$newline"
            shift 2
            ;;
        --qemu-arg) [ $# -ge 2 ] || usage; qemu_args="$qemu_args$2$newline"; shift 2 ;;
        --timeout) [ $# -ge 2 ] || usage; timeout_seconds="$2"; shift 2 ;;
        --*) usage ;;
        *) break ;;
    esac
done

[ $# -eq 2 ] || usage
kernel="$1"
output_dir="$2"

case "$expected" in
    pass | panic | hang) ;;
    *) usage ;;
esac

if [ "$expected_reason_given" = true ]; then
    if [ -z "$expected_reason" ]; then
        echo "error: --expect-reason must not be empty" >&2
        exit 2
    fi
    if [ "$expected" != panic ]; then
        echo "error: --expect-reason needs --expect panic" >&2
        exit 2
    fi
fi

case "$timeout_seconds" in
    '' | *[!0-9]*) usage ;;
esac

if [ "$timeout_seconds" -eq 0 ]; then
    echo "error: --timeout must be at least 1 second; 0 would mean no limit" >&2
    exit 2
fi

if [ ! -f "$kernel" ]; then
    echo "error: no kernel at $kernel" >&2
    exit 2
fi

# MARK: - Boot

# Start from empty logs, so nothing from an earlier run can decide this one.
mkdir -p "$output_dir"
raw_serial_log="$output_dir/serial-raw.log"
serial_log="$output_dir/serial.log"
qemu_log="$output_dir/qemu.log"
qemu_stderr_log="$output_dir/qemu-stderr.log"
rm -f "$raw_serial_log" "$serial_log" "$qemu_log" "$qemu_stderr_log"

# Ends the run when the script itself is interrupted: the timeout passes the TERM on to QEMU, and
# kills it if it does not exit within the grace period. The run is not classified.
stop_on_interrupt() {
    trap - INT TERM HUP
    kill -TERM "$timeout_pid" 2> /dev/null
    wait "$timeout_pid" 2> /dev/null
    echo "BOOT TEST: interrupted (expected $expected); QEMU stopped, run not classified"
    exit "$INTERRUPTED_STATUS"
}

# The extra QEMU arguments become the positional parameters, one word each, whatever they hold.
set --
while IFS= read -r argument; do
    [ -z "$argument" ] || set -- "$@" "$argument"
done << EOF
$qemu_args
EOF

# Boot under the timeout, in the background so the script can still take a signal while it waits.
# QEMU's own messages, such as the note it prints when the timeout ends it, go to a file. The
# machine flags are split into words on purpose; the extra arguments follow them.
started_at=$(date +%s)
# shellcheck disable=SC2086
"$TIMEOUT_PROGRAM" -k "$KILL_GRACE_SECONDS" "$timeout_seconds" \
    "$QEMU" $QEMU_MACHINE_FLAGS "$@" \
    -serial "file:$raw_serial_log" \
    -d int,guest_errors -D "$qemu_log" \
    -kernel "$kernel" < /dev/null 2> "$qemu_stderr_log" &
timeout_pid=$!
trap stop_on_interrupt INT TERM HUP
wait "$timeout_pid"
qemu_status=$?
trap - INT TERM HUP
elapsed_seconds=$(($(date +%s) - started_at))

# MARK: - Classification

# The kernel writes a carriage return before every line feed; the checks compare plain lines.
touch "$raw_serial_log"
if ! tr -d '\r' < "$raw_serial_log" > "$serial_log"; then
    echo "BOOT TEST: error: could not convert $raw_serial_log to $serial_log; run not classified"
    exit 1
fi

if [ "$qemu_status" -eq "$TIMEOUT_STATUS" ] || [ "$qemu_status" -eq "$KILLED_STATUS" ]; then
    outcome=hang
elif [ "$qemu_status" -ne 0 ]; then
    outcome=qemu-error
elif grep -qF "$PANIC_PREFIX" "$serial_log"; then
    outcome=panic
elif grep -qxF "$PASS_MARKER" "$serial_log"; then
    outcome=pass
else
    outcome=no-marker
fi

# MARK: - Requirements

# The two helpers below hand their text to awk through the environment, which awk reads as it is;
# `awk -v` would interpret backslashes in it.

# Prints the rest of the first panic line in the serial log: the text after the panic prefix,
# wherever the prefix starts. Prints nothing when no panic was printed.
first_panic_text() {
    BOOT_TEST_TEXT="$PANIC_PREFIX" awk '
        !found && (start = index($0, ENVIRON["BOOT_TEST_TEXT"])) > 0 {
            print substr($0, start + length(ENVIRON["BOOT_TEST_TEXT"]))
            found = 1
        }
    ' "$serial_log"
}

# Prints the text $1 without the " (<file>:<line>)" that `panic` appends to its reason; prints it
# unchanged when it does not end that way.
without_panic_location() {
    printf '%s\n' "$1" | sed 's/ ([^()]*:[0-9][0-9]*)$//'
}

# Succeeds when some line of the serial log starts with the text $1, compared as plain text.
has_line_starting_with() {
    BOOT_TEST_TEXT="$1" awk '
        index($0, ENVIRON["BOOT_TEST_TEXT"]) == 1 { found = 1 }
        END { exit !found }
    ' "$serial_log"
}

echo "BOOT TEST: $outcome (expected $expected) in ${elapsed_seconds}s"

# Checked only when the outcome is the expected one; a wrong outcome has already failed.
requirements_met=true

requirement_failed() {
    printf 'BOOT TEST: requirement failed: %s\n' "$1"
    requirements_met=false
}

if [ "$outcome" = "$expected" ]; then
    # A panic stops all other cores before printing. A second panic or output after the
    # diagnosis means another writer was still running, even if the first reason was right.
    if [ "$expected" = panic ]; then
        BOOT_TEST_TEXT="$PANIC_PREFIX" awk '
            BEGIN { prefix = ENVIRON["BOOT_TEST_TEXT"] }
            index($0, prefix) {
                if (index($0, prefix) != 1 || index(substr($0, length(prefix) + 1), prefix)) bad = 1
                panics++
                last = NR
            }
            END { exit (bad || panics != 1 || last != NR) }
        ' "$serial_log" || requirement_failed "expected one final panic line"
    fi

    # A deliberate hang stops before it passes and without panicking; a kernel that printed either
    # and then hung has hung for another reason.
    if [ "$expected" = hang ]; then
        if grep -qF "$PASS_MARKER" "$serial_log"; then
            requirement_failed "a hang must not print the pass marker \"$PASS_MARKER\""
        fi
        if grep -qF "$PANIC_PREFIX" "$serial_log"; then
            requirement_failed "a hang must not print the panic prefix \"$PANIC_PREFIX\""
        fi
    fi

    if [ "$expected_reason_given" = true ]; then
        panic_text=$(first_panic_text)
        reason=$(without_panic_location "$panic_text")
        if [ "$reason" = "$panic_text" ]; then
            requirement_failed "the panic line has no \" (<file>:<line>)\" after its reason: \"$panic_text\""
        elif [ "$reason" != "$expected_reason" ]; then
            requirement_failed "the panic reason is \"$reason\", expected \"$expected_reason\""
        fi
    fi

    while IFS= read -r line_start; do
        if [ -n "$line_start" ] && ! has_line_starting_with "$line_start"; then
            requirement_failed "no line starts with \"$line_start\""
        fi
    done << EOF
$expected_line_starts
EOF

    while IFS= read -r line_start; do
        if [ -n "$line_start" ] && has_line_starting_with "$line_start"; then
            requirement_failed "a line starts with \"$line_start\""
        fi
    done << EOF
$rejected_line_starts
EOF
fi

# MARK: - Report

if [ "$outcome" = qemu-error ]; then
    echo "QEMU exited with status $qemu_status:"
    cat "$qemu_stderr_log"
fi
echo "--- serial log ($serial_log)"
cat "$serial_log"
echo "---"

[ "$outcome" = "$expected" ] && [ "$requirements_met" = true ]
