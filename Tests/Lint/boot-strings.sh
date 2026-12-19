#!/bin/sh
# Checks that the boot's lines agree between the kernel and the tests that expect them.
#
# Usage: sh Tests/Lint/boot-strings.sh   (from the repository root; `make lint` runs it)
#
# The kernel prints its pass marker, its panic prefix and the lines the boot tests look for from
# Swift constants; the tests hold the same text in mk/boot-lines.mk and in `Tests/Boot/`. Neither side
# can import the other, so this check reads both and compares them: a Swift constant must equal the
# test's text, or start it when the test's text goes on with what the kernel prints after it. Prints
# one line per disagreement, "<file>: <what differs>", then "BOOT STRINGS: passed" or
# "BOOT STRINGS: <n> disagreement(s)", and exits 0 only when there is none. A value it cannot find
# is a disagreement too, so a renamed constant fails here instead of passing unchecked.

# MARK: - Where each side lives

THIS_FILE=Tests/Lint/boot-strings.sh
MAKEFILE=Makefile
BOOT_LINES=mk/boot-lines.mk
BOOT_TEST=Tests/Boot/boot-test.sh
FAULT_CHECK=Tests/Boot/check-fault.sh
KERNEL_MAIN=Kernel/Core/Boot/KernelMain.swift
DIRECT_PROFILE=System/Profiles/Direct.swift
BOOT_TICKS=Kernel/Core/Boot/BootTicks.swift
CORE_STARTUP=Kernel/Core/Boot/CoreStartup.swift
PANIC=Kernel/Core/Panic/Panic.swift
DISCOVERY_ERROR=Kernel/Drivers/Discovery/DiscoveryError.swift
FAULT=Kernel/Arch/aarch64/Exceptions/Fault.swift
MACHINE=Kernel/Arch/aarch64/Machine/Machine.swift

disagreements=0

# MARK: - Reading and comparing

report() {
    echo "$1: $2"
    disagreements=$((disagreements + 1))
}

# The text of `let <name>: StaticString = "<text>"` in a Swift file.
swift_string() {
    sed -n "s/^.*let $2: StaticString = \"\(.*\)\"\$/\1/p" "$1" | head -n 1
}

# The value of `let <name>: <integer type> = <value>` in a Swift file, as written.
swift_integer() {
    sed -n "s/^.*let $2: U*Int[0-9]* = \([0-9a-fA-Fx_]*\)\$/\1/p" "$1" | head -n 1
}

# Read the value as written, preserving references to other variables, from the boot tests' lines or
# the root Makefile.
make_value() {
    cat "$BOOT_LINES" "$MAKEFILE" | sed -n "s/^$1 := //p" | head -n 1
}

# A diagnostic must start with the shared prefix. Compare the rest with the kernel.
make_line() {
    make_value "$1" | sed -n 's/^$(SYSTEM_NAME): //p'
}

# The message following the shared system prefix in a shell assignment.
shell_value() {
    sed -n 's/^ *'"$2"'="${SYSTEM_NAME}: \(..*\)"$/\1/p' "$1" | head -n 1
}

# A hexadecimal literal as 16 lower-case digits: `0xffff_0000_0000_0000` becomes ffff000000000000.
sixteen_digits() {
    [ -n "$1" ] || return 0
    echo "$1" | sed 's/^0x//; s/_//g' | tr 'A-F' 'a-f' |
        awk '{ while (length($0) < 16) $0 = "0" $0; print }'
}

# Reports <file> unless <kernel's text> and <test's text> are both found and equal.
require_equal() {
    if [ -z "$2" ] || [ -z "$3" ]; then
        report "$1" "cannot find $4; update $THIS_FILE to match"
    elif [ "$2" != "$3" ]; then
        report "$1" "$4 differ: the kernel says \"$2\", the test expects \"$3\""
    fi
}

# Reports <file> unless the test's text starts with the kernel's, whose trailing spaces the
# Makefile cannot keep and are not compared.
require_start() {
    kernel_text=$(echo "$2" | sed 's/ *$//')
    if [ -z "$kernel_text" ] || [ -z "$3" ]; then
        report "$1" "cannot find $4; update $THIS_FILE to match"
    else
        case "$3" in
        "$kernel_text"*) ;;
        *) report "$1" "$4 differ: the test expects \"$3\", which does not start with \
the kernel's \"$kernel_text\"" ;;
        esac
    fi
}

# Reports <file> unless it holds the string literal "<text>".
require_literal() {
    if [ -z "$2" ]; then
        report "$1" "cannot find $3; update $THIS_FILE to match"
    elif ! grep -qF "\"$2\"" "$1"; then
        report "$1" "$3: no string literal \"$2\", which the test expects"
    fi
}

# MARK: - The system name

# A literal prefix in either the producers or the expectations would survive a rename.
system_name=$(sh Tools/system-name.sh) || exit 1
if grep -rnF -e "$system_name: " -e "Welcome to $system_name" \
    Kernel/Core System Loader/EFI Domains Tests/Guest/Domains Tests/Boot Tests/UEFI "$MAKEFILE" mk Loader/Makefile; then
    report "$THIS_FILE" "use the shared system name for diagnostics, document titles and expectations"
fi

# MARK: - The markers

require_equal "$BOOT_TEST" "$(swift_string "$DIRECT_PROFILE" bootPassMarker)" \
    "$(shell_value "$BOOT_TEST" PASS_MARKER)" "the pass marker (bootPassMarker, PASS_MARKER)"
require_equal "$BOOT_TEST" "$(swift_string "$PANIC" panicPrefix)" \
    "$(shell_value "$BOOT_TEST" PANIC_PREFIX)" "the panic prefix (panicPrefix, PANIC_PREFIX)"

# MARK: - The boot tests' lines

require_equal "$BOOT_LINES" "$(swift_string "$DIRECT_PROFILE" deliberatePanicReason)" \
    "$(make_value SELFTEST_PANIC_REASON)" "the deliberate panic's reason (SELFTEST_PANIC_REASON)"
require_start "$BOOT_LINES" "$(swift_string "$KERNEL_MAIN" bannerLineStart)" \
    "$(make_line BANNER_LINE_START)" "the banner line (BANNER_LINE_START)"
require_start "$BOOT_LINES" "$(swift_string "$KERNEL_MAIN" translationLineStart)" \
    "$(make_line TRANSLATION_LINE_START)" "the translation line (TRANSLATION_LINE_START)"
require_start "$BOOT_LINES" "$(swift_string "$KERNEL_MAIN" memoryLineStart)" \
    "$(make_line BOOT_MEMORY_LINE)" "the memory line (BOOT_MEMORY_LINE)"
require_start "$BOOT_LINES" "$(swift_string "$KERNEL_MAIN" memoryLineStart)" \
    "$(make_line LARGER_MEMORY_LINE)" "the larger memory line (LARGER_MEMORY_LINE)"
require_literal "$DISCOVERY_ERROR" "$(make_value SECOND_OWNER_PANIC_REASON)" \
    "the second owner's reason (SECOND_OWNER_PANIC_REASON)"

require_literal Tests/Guest/Boot/ExceptionMigration.swift "$(make_line EXCEPTION_MIGRATION_LINE)\n" \
    "the migration line (EXCEPTION_MIGRATION_LINE)"

# The timer line is the kernel's start, the timer's interrupt ID from QEMU's device tree, then the
# words the kernel writes after the ID.
timer_line=$(make_line TIMER_LINE_START)
require_start "$BOOT_LINES" "$(swift_string "$BOOT_TICKS" timerLineStart)" "$timer_line" \
    "the timer line (TIMER_LINE_START)"
timer_words=$(echo "$timer_line" | sed -n 's/^.*[0-9]\(, [a-z ]*\)$/\1/p')
require_literal "$BOOT_TICKS" "$timer_words " \
    "the words after the timer's interrupt ID (TIMER_LINE_START)"

# The last tick's line is the kernel's start and the number of ticks it waits for.
require_start "$BOOT_LINES" "$(swift_string "$BOOT_TICKS" tickLineStart)" \
    "$(make_line LAST_TICK_LINE)" \
    "the last tick's line (LAST_TICK_LINE)"
require_equal "$BOOT_LINES" "$(swift_integer "$BOOT_TICKS" ticksBeforeEnd)" \
    "$(make_value TICK_INTERRUPTS)" \
    "the number of ticks (ticksBeforeEnd, TICK_INTERRUPTS)"

require_literal Tests/Guest/Boot/Storage/StorageTest.swift "$(make_line STORAGE_PROFILE_LINE)\\n" \
    "the focused storage run's resource check (STORAGE_PROFILE_LINE)"

# The cores' demonstration's lines, and the line a panic prints when a core did not stop, are the
# kernel's literals without their line feed.
CORES_DEMONSTRATION=Tests/Guest/Boot/CoresDemonstration.swift
require_literal "$CORES_DEMONSTRATION" "$(make_line CORES_AT_ONCE_LINE)\\n" \
    "the line of two domains at once (spinnersLine, CORES_AT_ONCE_LINE)"
require_literal "$CORES_DEMONSTRATION" "$(make_line CORES_WAKE_LINE)\\n" \
    "the line of the idle core woken (wakeLine, CORES_WAKE_LINE)"
require_literal Tests/Guest/Boot/TwinDemonstration.swift "$(make_line BOX_TWINS_AT_ONCE_LINE)\\n" \
    "the line of the twins at once (atOnceLine, BOX_TWINS_AT_ONCE_LINE)"
require_literal "$PANIC" "$(make_line CORES_NOT_STOPPED_LINE)\\n" \
    "the line of a core that did not stop (coresNotStoppedLine, CORES_NOT_STOPPED_LINE)"

# The cores' line is the kernel's start, the number of cores, then the kernel's end without its line
# feed.
cores_line=$(make_line CORES_LINE)
require_start "$BOOT_LINES" "$(swift_string "$CORE_STARTUP" lineStart)" "$cores_line" \
    "the cores' line (CORES_LINE)"
cores_line_end=$(swift_string "$CORE_STARTUP" lineEnd | sed 's/\\n$//')
if [ -z "$cores_line_end" ] || [ -z "$cores_line" ]; then
    report "$BOOT_LINES" "cannot find the end of the cores' line (lineEnd, CORES_LINE); update $THIS_FILE to match"
else
    case "$cores_line" in
    *"$cores_line_end") ;;
    *) report "$BOOT_LINES" "the end of the cores' line differs: the kernel says \"$cores_line_end\", \
the test expects \"$cores_line\"" ;;
    esac
fi

# MARK: - The fault lines

# Each reason the fault check expects, the text before its first colon, is a reason the kernel
# names a fault with.
reasons=$(sed -n "s/^ *reason=[\"']\([^:]*\):.*/\1/p" "$FAULT_CHECK")
if [ -z "$reasons" ]; then
    report "$FAULT_CHECK" "cannot find its reasons; update $THIS_FILE to match"
fi
echo "$reasons" | sort -u | while IFS= read -r reason; do
    [ -n "$reason" ] || continue
    grep -qF "\"$reason\"" "$FAULT" ||
        echo "$FAULT: no fault reason \"$reason\", which $FAULT_CHECK expects"
done > "${TMPDIR:-/tmp}/boot-strings.$$"
while IFS= read -r line; do
    report "${line%%: *}" "${line#*: }"
done < "${TMPDIR:-/tmp}/boot-strings.$$"
rm -f "${TMPDIR:-/tmp}/boot-strings.$$"

require_literal "$KERNEL_MAIN" "$(shell_value "$FAULT_CHECK" previous)" \
    "the half line before the deliberate read (previous in $FAULT_CHECK)"

# The deliberate reads' addresses, in the order the fault check names them: the upper half's, then
# the one near address zero.
addresses=$(sed -n 's/^.*\[ "\$address" = \([0-9a-f]\{16\}\) \].*/\1/p' "$FAULT_CHECK")
require_equal "$FAULT_CHECK" "$(sixteen_digits "$(swift_integer "$MACHINE" upperHalfAddress)")" \
    "$(echo "$addresses" | sed -n 1p)" "the upper half's deliberate read address (upperHalfAddress)"
require_equal "$FAULT_CHECK" "$(sixteen_digits "$(swift_integer "$MACHINE" nearNullAddress)")" \
    "$(echo "$addresses" | sed -n 2p)" "the deliberate read near zero's address (nearNullAddress)"

# MARK: - Result

if [ "$disagreements" -eq 0 ]; then
    echo "BOOT STRINGS: passed"
    exit 0
fi

echo "BOOT STRINGS: $disagreements disagreement(s)"
exit 1
