#!/bin/sh
# Checks the rules of the source tree that the formatter cannot: which layer imports what, what the
# portable kernel may name, where single-owner facts live, banned words, and file length.
#
# Usage: sh Tests/Lint/source-checks.sh   (from the repository root; `make lint` runs it)
#
# Prints one line per violation, "<file>:<line>: <rule>", then "SOURCE CHECKS: passed" or
# "SOURCE CHECKS: <n> violation(s)", and exits 0 only when there are none. This file itself is not
# checked, since it must spell out what it forbids.

set -u

# MARK: - Rules

# The modules each layer may import. A layer is a folder under Kernel/; its module is named after
# it, and the dependencies point down.
SUPPORT_IMPORTS=''
ARCH_IMPORTS='Support ArchAssembly'
DRIVERS_IMPORTS='Support _Volatile'
CORE_IMPORTS='Arch Drivers Support'

# Bottom-layer names that must not appear under Kernel/Core: `Core` reaches the machine only
# through `Machine` and the console only as a `ByteSink`, so a second bottom layer can stand under
# it unchanged.
CORE_FORBIDDEN_WORDS='PL011 MMIORegion Register PSCI ExceptionLevel'

# A prefix every assembly routine and linker address carries; none of them may appear in Core.
ASSEMBLY_PREFIX='arch_'

# Conditional compilation on the host system, banned where the code must build unchanged for the
# machine and for the hosted application.
HOST_CONDITION_PATTERN='#(if|elseif).*(os|arch)\(|canImport'

# The early console's address, which only its driver file may hold among the kernel's sources.
# Host tests may use the same number as a sample value: there it is not a fact about the machine.
CONSOLE_ADDRESS=0x09000000
CONSOLE_ADDRESS_OWNER=Kernel/Drivers/Serial/EarlyConsole.swift

# The kernel's load address, which only the linker script may hold among the kernel's sources.
KERNEL_BASE=0x40200000
KERNEL_BASE_OWNER=Kernel/Arch/aarch64/Boot/kernel.ld

# The panic path's second owner of the console: defined by the console, used only by `panic`.
STEAL_FOR_PANIC_FILES='Kernel/Drivers/Serial/EarlyConsole.swift Kernel/Core/Panic/Panic.swift'

# Words that never land: unfinished work, and a stop that bypasses the kernel's panic.
BANNED_WORDS_PATTERN='fatalError|TODO|FIXME'

# The most lines a Swift file may have before it is split.
MAX_SWIFT_FILE_LINES=400

# MARK: - Files

THIS_FILE=Tests/Lint/source-checks.sh

if [ ! -d Kernel ] || [ ! -f Makefile ]; then
    echo "error: run from the repository root" >&2
    exit 2
fi

violations=0

report() {
    echo "$1: $2"
    violations=$((violations + 1))
}

# Every source file the checks read: Swift, assembly, headers, module maps, linker scripts, shell
# scripts, the Makefile and the package manifest. Build output is not source.
source_files() {
    {
        find Kernel Tests -type f \( -name '*.swift' -o -name '*.S' -o -name '*.h' -o -name '*.modulemap' \
            -o -name '*.ld' -o -name '*.sh' \)
        echo Makefile
        echo Package.swift
    } | grep -vx "$THIS_FILE" | sort
}

swift_files_in() {
    find "$1" -type f -name '*.swift' 2>/dev/null | sort
}

# MARK: - Imports

# Reports every import in a layer's Swift files that is not on the layer's list.
check_imports() {
    layer_dir="$1"
    allowed="$2"

    for file in $(swift_files_in "$layer_dir"); do
        grep -nE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]' "$file" |
            while IFS= read -r match; do
                line="${match%%:*}"
                module=$(echo "$match" | sed -E 's/^[0-9]+:[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([A-Za-z_]+).*/\2/')
                case " $allowed " in
                    *" $module "*) ;;
                    *) echo "$file:$line: $layer_dir may not import $module" ;;
                esac
            done
    done
}

# MARK: - Literals

# Writes a hexadecimal literal in one canonical form: no separators, lower case, no leading
# zeros. "0x0900_0000" and "0x9000000" both become "0x9000000".
canonical_hex() {
    echo "$1" | tr -d '_' | tr 'A-FX' 'a-fx' | sed -E 's/^0x0*/0x/'
}

# Prints "<file>:<line>" for every hexadecimal literal in a file equal to a value, whatever its
# separators and leading zeros.
find_hex_value() {
    file="$1"
    wanted=$(canonical_hex "$2")

    grep -noE '0[xX][0-9A-Fa-f_]+' "$file" |
        while IFS= read -r match; do
            if [ "$(canonical_hex "${match#*:}")" = "$wanted" ]; then
                echo "$file:${match%%:*}"
            fi
        done
}

# MARK: - Checks

import_violations=$(
    check_imports Kernel/Support "$SUPPORT_IMPORTS"
    check_imports Kernel/Arch "$ARCH_IMPORTS"
    check_imports Kernel/Drivers "$DRIVERS_IMPORTS"
    check_imports Kernel/Core "$CORE_IMPORTS"
)
if [ -n "$import_violations" ]; then
    echo "$import_violations"
    violations=$((violations + $(echo "$import_violations" | wc -l)))
fi

for file in $(swift_files_in Kernel/Core); do
    for word in $CORE_FORBIDDEN_WORDS; do
        for line in $(grep -nw "$word" "$file" | cut -d: -f1); do
            report "$file:$line" "Kernel/Core names the bottom-layer type $word"
        done
    done

    for line in $(grep -n "$ASSEMBLY_PREFIX" "$file" | cut -d: -f1); do
        report "$file:$line" "Kernel/Core names an assembly symbol ($ASSEMBLY_PREFIX...)"
    done
done

for file in $(swift_files_in Kernel/Core) $(swift_files_in Kernel/Support); do
    for line in $(grep -nE "$HOST_CONDITION_PATTERN" "$file" | cut -d: -f1); do
        report "$file:$line" "conditional compilation on the host system"
    done
done

for file in $(source_files); do
    case " $STEAL_FOR_PANIC_FILES " in
        *" $file "*) ;;
        *)
            for line in $(grep -n 'stealForPanic' "$file" | cut -d: -f1); do
                report "$file:$line" "stealForPanic is used only by panic"
            done
            ;;
    esac

    for line in $(grep -nE "$BANNED_WORDS_PATTERN" "$file" | cut -d: -f1); do
        report "$file:$line" "banned word ($BANNED_WORDS_PATTERN)"
    done
done

for file in $(source_files | grep '^Kernel/'); do
    if [ "$file" != "$CONSOLE_ADDRESS_OWNER" ]; then
        for location in $(find_hex_value "$file" "$CONSOLE_ADDRESS"); do
            report "$location" "the console's address belongs to $CONSOLE_ADDRESS_OWNER"
        done
    fi

    if [ "$file" != "$KERNEL_BASE_OWNER" ]; then
        for location in $(find_hex_value "$file" "$KERNEL_BASE"); do
            report "$location" "the kernel's load address belongs to $KERNEL_BASE_OWNER"
        done
    fi
done

for file in $(source_files | grep '\.swift$'); do
    line_count=$(wc -l < "$file" | tr -d ' ')
    if [ "$line_count" -gt "$MAX_SWIFT_FILE_LINES" ]; then
        report "$file" "$line_count lines; split files past $MAX_SWIFT_FILE_LINES"
    fi
done

# MARK: - Result

if [ "$violations" -eq 0 ]; then
    echo "SOURCE CHECKS: passed"
    exit 0
fi

echo "SOURCE CHECKS: $violations violation(s)"
exit 1
