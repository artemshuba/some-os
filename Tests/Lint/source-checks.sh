#!/bin/sh
# Checks the rules of the source tree that the formatter cannot: which layer imports what, what the
# portable kernel may name, who may make MMIO registers, where single-owner facts live, banned
# words, and file length.
#
# Usage: sh Tests/Lint/source-checks.sh   (from the repository root; `make lint` runs it)
#
# Prints one line per violation, "<file>:<line>: <rule>", then "SOURCE CHECKS: passed" or
# "SOURCE CHECKS: <n> violation(s)", and exits 0 only when there are none. This file itself is not
# checked, since it must spell out what it forbids.

set -u

# MARK: - Rules

# The modules each layer may import. A layer is a folder under Kernel/; its module is named after
# it, and the dependencies point down. The build enforces the same through each module's search
# paths; this check names the offending line.
SUPPORT_IMPORTS=''
ARCH_IMPORTS='Support ArchAssembly'
DRIVERS_IMPORTS='Support _Volatile'
CORE_IMPORTS='Arch Drivers Support'

# The start of an import declaration, with any attributes (`@_spi(Name)`, `@testable`) and
# modifiers (`public`, `internal`, `package`) before the keyword.
IMPORT_DECLARATION='^[[:space:]]*((@[A-Za-z_]+(\([^)]*\))?|[a-z]+)[[:space:]]+)*import[[:space:]]+'

# The kind keyword of a scoped import, such as `import struct Module.Type`.
IMPORT_KIND='(typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+'

# Bottom-layer names that must not appear under Kernel/Core: `Core` reaches the machine only
# through `Machine` and the console only as a `ByteSink`, so a second bottom layer can stand under
# it unchanged.
CORE_FORBIDDEN_WORDS='PL011 MMIORegion Register PSCI ExceptionLevel'

# The prefix every assembly routine and linker address carries, as the start of a word; none of
# them may appear in Core.
ASSEMBLY_SYMBOL_PATTERN='(^|[^A-Za-z0-9_])arch_'

# Conditional compilation on the host system, banned where the code must build unchanged for the
# machine and for the hosted application.
HOST_CONDITION_PATTERN='#(if|elseif).*(os|arch)\(|canImport'

# The MMIO fence. Only a region makes a register from an address, and only the early console makes
# a region from a constant; everywhere else a register comes from a region a driver was given.
# Each rule lists the files that may contain the call, the defining file included.
REGISTER_FROM_ADDRESS='(^|[^A-Za-z0-9_])Register(<[^>]*>)?[[:space:]]*\([[:space:]]*address:'
REGISTER_FROM_ADDRESS_FILES='Kernel/Drivers/MMIO/MMIORegion.swift Kernel/Drivers/MMIO/Register.swift'
REGION_FROM_ADDRESSES='(^|[^A-Za-z0-9_])MMIORegion[[:space:]]*\([[:space:]]*identityMapped:'
REGION_FROM_ADDRESSES_FILES='Kernel/Drivers/Serial/EarlyConsole.swift Kernel/Drivers/MMIO/MMIORegion.swift'

# The file that owns the early console's address. The address itself is read from that file's
# `baseAddress` constant, so this check never holds a copy that could drift from it.
CONSOLE_ADDRESS_OWNER=Kernel/Drivers/Serial/EarlyConsole.swift
CONSOLE_ADDRESS_CONSTANT=baseAddress

# The file that owns the kernel's load address. The address is computed from that file's
# `RAM_BASE` and `DEVICE_TREE_RESERVE`, the way the file itself computes `KERNEL_BASE`.
KERNEL_BASE_OWNER=Kernel/Arch/aarch64/Boot/kernel.ld
KERNEL_BASE_DEFINITION='KERNEL_BASE = RAM_BASE + DEVICE_TREE_RESERVE;'

# Where the two addresses may appear anyway: the host tests use the same numbers as sample values,
# which say nothing about the machine.
ADDRESS_SAMPLE_DIR=Tests/SupportTests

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
        find Kernel Tests -type f \( -name '*.swift' -o -name '*.S' -o -name '*.h' \
            -o -name '*.modulemap' -o -name '*.ld' -o -name '*.sh' \)
        echo Makefile
        echo Package.swift
    } | grep -vx "$THIS_FILE" | sort
}

swift_files_in() {
    find "$1" -type f -name '*.swift' 2>/dev/null | sort
}

# Whether a word is in a space-separated list.
is_listed() {
    case " $2 " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}

# MARK: - Imports

# Reports every import in a layer's Swift files that is not on the layer's list.
check_imports() {
    layer_dir="$1"
    allowed="$2"

    for file in $(swift_files_in "$layer_dir"); do
        grep -nE "$IMPORT_DECLARATION" "$file" |
            while IFS= read -r match; do
                module=$(echo "${match#*:}" |
                    sed -E "s/$IMPORT_DECLARATION//; s/^$IMPORT_KIND//; s/^([A-Za-z_][A-Za-z0-9_]*).*/\1/")
                if ! is_listed "$module" "$allowed"; then
                    echo "$file:${match%%:*}: $layer_dir may not import $module"
                fi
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

# The value of a `NAME = 0x...;` assignment in the linker script, or nothing.
linker_constant() {
    sed -nE "s/^$1 = (0x[0-9A-Fa-f]+);.*/\1/p" "$KERNEL_BASE_OWNER"
}

# The kernel's load address as the linker script computes it, or nothing when the script no longer
# computes it the way this check expects.
derive_kernel_base() {
    ram_base=$(linker_constant RAM_BASE)
    device_tree_reserve=$(linker_constant DEVICE_TREE_RESERVE)

    if [ -n "$ram_base" ] && [ -n "$device_tree_reserve" ] &&
        grep -qxF "$KERNEL_BASE_DEFINITION" "$KERNEL_BASE_OWNER"; then
        printf '0x%x\n' $((ram_base + device_tree_reserve))
    fi
}

# The early console's address as its owner file defines it, or nothing.
derive_console_address() {
    sed -nE "s/.*static let $CONSOLE_ADDRESS_CONSTANT[^=]*=[[:space:]]*(0x[0-9A-Fa-f_]+).*/\1/p" \
        "$CONSOLE_ADDRESS_OWNER" | head -n 1
}

# Reports every occurrence of a fact outside its owner file and the host tests' sample values.
check_single_owner() {
    value="$1"
    owner="$2"
    description="$3"

    for file in $(source_files | grep -v "^$ADDRESS_SAMPLE_DIR/"); do
        if [ "$file" != "$owner" ]; then
            for location in $(find_hex_value "$file" "$value"); do
                report "$location" "$description belongs to $owner"
            done
        fi
    done
}

# Reports every line matching a pattern in a file that is not on the list.
check_confined() {
    pattern="$1"
    allowed_files="$2"
    description="$3"

    for file in $(source_files); do
        if ! is_listed "$file" "$allowed_files"; then
            for line in $(grep -nE "$pattern" "$file" | cut -d: -f1); do
                report "$file:$line" "$description"
            done
        fi
    done
}

# MARK: - Layers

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

    for line in $(grep -nE "$ASSEMBLY_SYMBOL_PATTERN" "$file" | cut -d: -f1); do
        report "$file:$line" "Kernel/Core names an assembly symbol (arch_...)"
    done
done

for file in $(swift_files_in Kernel/Core) $(swift_files_in Kernel/Support); do
    for line in $(grep -nE "$HOST_CONDITION_PATTERN" "$file" | cut -d: -f1); do
        report "$file:$line" "conditional compilation on the host system"
    done
done

# MARK: - The MMIO fence

check_confined "$REGISTER_FROM_ADDRESS" "$REGISTER_FROM_ADDRESS_FILES" \
    "only MMIORegion makes a Register from an address"
check_confined "$REGION_FROM_ADDRESSES" "$REGION_FROM_ADDRESSES_FILES" \
    "only EarlyConsole makes an MMIORegion from a constant"
check_confined 'stealForPanic' "$STEAL_FOR_PANIC_FILES" "stealForPanic is used only by panic"

# MARK: - Single owners

kernel_base=$(derive_kernel_base)
if [ -z "$kernel_base" ]; then
    report "$KERNEL_BASE_OWNER" "cannot find \"$KERNEL_BASE_DEFINITION\" with hexadecimal RAM_BASE and \
DEVICE_TREE_RESERVE; update $THIS_FILE to match"
else
    check_single_owner "$kernel_base" "$KERNEL_BASE_OWNER" "the kernel's load address"
fi

# A tree without the console driver has no console address to protect.
if [ -f "$CONSOLE_ADDRESS_OWNER" ]; then
    console_address=$(derive_console_address)
    if [ -z "$console_address" ]; then
        report "$CONSOLE_ADDRESS_OWNER" "cannot find \"static let $CONSOLE_ADDRESS_CONSTANT\" with a \
hexadecimal value; update $THIS_FILE to match"
    else
        check_single_owner "$console_address" "$CONSOLE_ADDRESS_OWNER" "the console's address"
    fi
fi

# MARK: - Words and length

for file in $(source_files); do
    for line in $(grep -nE "$BANNED_WORDS_PATTERN" "$file" | cut -d: -f1); do
        report "$file:$line" "banned word ($BANNED_WORDS_PATTERN)"
    done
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
