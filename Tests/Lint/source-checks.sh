#!/bin/sh
# Checks the rules of the source tree that the formatter cannot: which layer imports what, what the
# portable kernel may name, who may make MMIO registers and interrupt lines, who may take the boot
# authority, who may exempt state with `nonisolated(unsafe)`, unmask interrupts, call the interrupt
# handler or switch threads, where
# single-owner facts live, who may name the platform's assumptions, who may say `unsafe`, that the
# two copies of QEMU's machine flags agree, banned words, and file length.
#
# Usage: sh Tests/Lint/source-checks.sh 'domain...' 'core-folder...'   (from the repository root;
#        `make lint` runs it with every domain the build registers, mk/modules.mk, and Core's folders)
#
# Prints one line per violation, "<file>:<line>: <rule>", then "SOURCE CHECKS: passed" or
# "SOURCE CHECKS: <n> violation(s)", and exits 0 only when there are none. This file itself is not
# checked, since it must spell out what it forbids.

set -u

# The typed domains' module names, as the build registers them: the domains are in three folders. Core's
# folders: kernel code, system profiles and guest scenarios, which are compiled into
# Core (CORE_FOLDERS in the Makefile) and keep every rule of Core's.
if [ $# -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
    echo "usage: source-checks.sh 'domain...' 'core-folder...'" >&2
    exit 2
fi
DOMAINS=$1
CORE_FOLDERS=$2

# MARK: - Rules

# The modules each layer may import. A layer is a folder under Kernel/; its module is named after
# it (the folder Platforms holds the module Platform), and the dependencies point down. The build
# enforces the same through each module's search paths; this check names the offending line.
# `Synchronization` is the toolchain's module of atomics; `_Concurrency` is the build's own
# (`Tools/build-concurrency.sh`), on Core's search path only. Core does not import Platform: the
# compiler cannot stop it, since Embedded Swift compiles every module's code in Core's step, so
# Platform's module is on Core's search path.
SUPPORT_IMPORTS='Synchronization'
PLATFORM_IMPORTS='Support'
ARCH_IMPORTS='Support Platform ArchAssembly Synchronization'
DRIVERS_IMPORTS='Support Platform _Volatile Synchronization'
# Core imports someOS, the typed domains, which it starts, the protocols, whose messages it carries
# between them, and the libraries those are built on: each registered domain, and each folder of
# Protocols/ and Libraries/, is one module.
CORE_IMPORTS="Arch Drivers Support Synchronization _Concurrency someOS $DOMAINS \
$(echo $(ls Protocols 2>/dev/null)) $(echo $(ls Libraries 2>/dev/null))"
SOMEOS_IMPORTS='_Concurrency _Volatile'
# A library imports the concurrency runtime alone, and a protocol someOS and the libraries: each
# folder of Libraries/ is one module. The build's domain rules say the same of them and of a domain.
LIBRARY_IMPORTS='_Concurrency'
PROTOCOL_IMPORTS="someOS $(echo $(ls Libraries 2>/dev/null))"

# The start of an import declaration, with any attributes (`@_spi(Name)`, `@testable`) and
# modifiers (`public`, `internal`, `package`) before the keyword.
IMPORT_DECLARATION='^[[:space:]]*((@[A-Za-z_]+(\([^)]*\))?|[a-z]+)[[:space:]]+)*import[[:space:]]+'

# The kind keyword of a scoped import, such as `import struct Module.Type`.
IMPORT_KIND='(typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+'

# Bottom-layer names that must not appear in Core's folders: `Core` reaches the machine only
# through `Machine` and the console only as a `ByteSink`, and never reads the platform's
# assumptions, so a second bottom layer can stand under it unchanged: it names `Console` and
# `InterruptController`, not the drivers behind them. `Platform` also covers the types nested in it,
# such as `Platform.FirmwareConduit`.
CORE_FORBIDDEN_WORDS="PL011 GICv2 MMIORegion Register PSCI ExceptionLevel Platform TranslationTables \
TranslationDescriptor VirtualAddress PageFrameAllocator"

# What a protocol may not name. A protocol is built in the kernel's package, so that its messages'
# witnesses can name their capabilities; the package also opens the capabilities' initializers and
# the kernel's link. A protocol declares message types and witnesses that call other types' own
# witnesses, so it never names a slot, makes a capability or calls the kernel.
PROTOCOL_FORBIDDEN_WORDS='SlotName KernelLink KernelServices ChainEntry ChainParts VirtioSegment slot'

# The prefix every assembly routine and linker address carries, as the start of a word; none of
# them may appear in Core.
ASSEMBLY_SYMBOL_PATTERN='(^|[^A-Za-z0-9_])arch_'

# Conditional compilation on the host system, banned where the code must build unchanged for the
# machine and for the hosted application.
HOST_CONDITION_PATTERN='#(if|elseif).*(os|arch)\(|canImport'

# The MMIO fence. Only a region makes a register from an address, and only the early console (from
# the platform's constant) and a claimed device (from its device tree node) make a region from
# addresses; everywhere else a register comes from a region a driver was given. Each rule lists the
# files that may contain the call, the defining file included.
REGISTER_FROM_ADDRESS='(^|[^A-Za-z0-9_])Register(<[^>]*>)?[[:space:]]*\([[:space:]]*address:'
REGISTER_FROM_ADDRESS_FILES='Kernel/Drivers/MMIO/Register.swift'
REGION_FROM_ADDRESSES='(^|[^A-Za-z0-9_])MMIORegion[[:space:]]*\([[:space:]]*identityMapped:'
REGION_FROM_ADDRESSES_FILES="Kernel/Drivers/Serial/EarlyConsole.swift Kernel/Drivers/Discovery/Device.swift \
Kernel/Drivers/MMIO/MMIORegion.swift"

# A volatile access made from a number: the register, in the drivers, and the device registers a
# driver domain holds, in someOS. Each checks that the address lies in a device's register window,
# which the kernel claimed and mapped. And a virtio queue's rings, in the drivers, at fixed offsets
# into the page of RAM the kernel took for them.
VOLATILE_FROM_ADDRESS='VolatileMappedRegister(<[^>]*>)?[[:space:]]*\([[:space:]]*unsafeBitPattern:'
VOLATILE_FROM_ADDRESS_FILES="Kernel/Drivers/MMIO/Register.swift Kernel/someOS/DeviceRegisters.swift \
Kernel/Drivers/Virtio/SplitQueue.swift"

# A pointer made from a number. Only four files in the CPU layer turn an address into a pointer:
# the table entries, the page frames and their bitmap, the device tree's window, and the bytes of a
# box's frames and of the bundled programs, each in RAM the kernel maps at its own address.
POINTER_FROM_ADDRESS='Unsafe(Mutable)?(Raw)?Pointer(<[^>]*>)?[[:space:]]*\([[:space:]]*bitPattern:'
# The separate EFI program reads identity-mapped firmware tables and explicitly allocated pages.
POINTER_FROM_ADDRESS_FILES="Loader/EFI/Firmware.swift Loader/EFI/Pages.swift \
Kernel/Arch/aarch64/Memory/IdentityTableMemory.swift \
Kernel/Arch/aarch64/Memory/KernelMemory.swift Kernel/Arch/aarch64/Machine/DeviceTreeBlob.swift \
Kernel/Arch/aarch64/Memory/MappedBytes.swift Kernel/someOS/PageBuffer.swift"

# The other right made from a number: an interrupt line, which only a claimed device makes from an
# entry of its node's `interrupts`. The line's public initializer, which claims a device from the
# inventory, is not this call.
LINE_FROM_ID='(^|[^A-Za-z0-9_])InterruptLine[[:space:]]*\([[:space:]]*id:'
LINE_FROM_ID_FILES='Kernel/Drivers/Discovery/Device.swift Kernel/Drivers/Interrupts/InterruptLine.swift'

# The file that owns the early console's address. The address itself is read from that file's
# `earlyConsoleBase` constant, so this check never holds a copy that could drift from it.
CONSOLE_ADDRESS_OWNER=Kernel/Platforms/QEMUVirt/Platform.swift
CONSOLE_ADDRESS_CONSTANT=earlyConsoleBase

# The file that owns the kernel's load address. The address is computed from that file's
# `RAM_BASE` and `DEVICE_TREE_RESERVE`, the way the file itself computes `KERNEL_BASE`.
KERNEL_BASE_OWNER=Kernel/Platforms/QEMUVirt/memory-map.ld
KERNEL_BASE_DEFINITION='KERNEL_BASE = RAM_BASE + DEVICE_TREE_RESERVE;'

# Where the two addresses may appear anyway: the host tests use the same numbers as sample values,
# which say nothing about the machine.
ADDRESS_SAMPLE_DIR=Tests/SupportTests

# The panic path's second owner of the console: defined by the console, used only by `panic`.
STEAL_FOR_PANIC_FILES='Kernel/Drivers/Serial/EarlyConsole.swift Kernel/Core/Panic/Panic.swift'

# The root of the kernel's authority over hardware: whoever takes it first holds every right to
# the machine. Defined by the authority, taken by `kernelMain`, and taken twice by its host test.
TAKE_ONCE='(^|[^A-Za-z0-9_])takeOnce([^A-Za-z0-9_]|$)'
TAKE_ONCE_FILES="Kernel/Support/Authority/BootAuthority.swift Kernel/Core/Boot/KernelMain.swift \
Tests/SupportTests/Authority/BootAuthorityTests.swift"

# The exemptions from the compiler's checks of shared state: the interrupt handler's devices,
# written once before interrupts are unmasked and touched only by the handler after; the kernel
# heap's state, written once and touched after only in thread context; the scheduler's run queue,
# touched only in thread context and never across a switch; the executor's job queue, and the
# clock's sleeping tasks, touched only in thread context and never across a switch; the typed domains'
# registry, touched only in thread context by kernel code; someOS's link to the kernel, written
# once before any domain runs; the started cores' first threads, touched only in thread context
# under the kernel lock; and the heap, the output and the input of a Swift program in a box, which has one
# thread.
NONISOLATED_UNSAFE='nonisolated\(unsafe\)'
NONISOLATED_UNSAFE_FILES="Kernel/Core/Interrupts/InterruptPath.swift Kernel/Core/Memory/KernelHeap.swift \
Kernel/Core/Threads/Scheduler.swift Kernel/Core/Threads/Scheduler+Cores.swift Kernel/Core/Concurrency/KernelExecutor.swift \
Kernel/Core/Concurrency/KernelClock.swift Kernel/Core/Domains/DomainRegistry.swift \
Kernel/someOS/KernelLink.swift Runtime/Swift/heap.swift Runtime/Swift/output.swift \
Runtime/Swift/input.swift"

# The switch between threads: the assembly routines are called only by `Machine`'s wrappers, and
# those only by the scheduler, whose run queue must agree with which thread runs, and which makes
# the first thread of a core it starts; the context's own type names them in its documentation; the
# stub Arch declares the wrappers too. Checked in Swift
# files; the assembly that defines the routines is not.
SWITCH_ROUTINES='(^|[^A-Za-z0-9_])arch_(switch|make)_context([^A-Za-z0-9_]|$)'
SWITCH_ROUTINES_FILES='Kernel/Arch/aarch64/Threads/Machine+Threads.swift'
SWITCH_CONTEXT='(^|[^A-Za-z0-9_])(switchContext|makeContext|adoptBootContext)([^A-Za-z0-9_]|$)'
SWITCH_CONTEXT_FILES="Kernel/Arch/aarch64/Threads/Machine+Threads.swift Kernel/Arch/aarch64/Threads/ThreadContext.swift \
Kernel/Core/Threads/Scheduler.swift Kernel/Core/Threads/Scheduler+Cores.swift \
Kernel/Arch/host-stub/Threads/Machine+Threads.swift"

# The C names Swift's runtime allocates through: defined once for the kernel, by its heap, and once for
# the Swift programs in boxes, by theirs. The two are never linked together.
RUNTIME_HOOK='@c\((posix_memalign|free|arc4random_buf)\)'
RUNTIME_HOOK_FILES='Kernel/Core/Memory/KernelHeap+RuntimeHooks.swift Runtime/Swift/heap.swift'

# The heap's own allocation and release, which only the runtime's hooks call: kernel code allocates
# by writing Swift.
HEAP_ENTRY='KernelHeap\.(allocate|deallocate)\('
HEAP_ENTRY_FILES='Kernel/Core/Memory/KernelHeap+RuntimeHooks.swift'

# The C names `print` writes each byte and `readLine` reads each line through: each defined once, for the
# Swift programs in boxes.
OUTPUT_HOOK='@c\((putchar|swift_stdlib_readLine_stdin)\)'
OUTPUT_HOOK_FILES='Runtime/Swift/output.swift Runtime/Swift/input.swift'

# The other C names the concurrency runtime calls: defined once, together.
CONCURRENCY_RUNTIME_NAME='@c\((malloc|abort|__cxa_pure_virtual|memset_s|strlen|strncpy|puts|vprintf|vsnprintf)\)'
CONCURRENCY_RUNTIME_NAME_FILES='Kernel/Core/Concurrency/RuntimeSupport.swift'

# A symbol named by hand with the Swift calling convention: the executor's hook, which
# `ExecutorImpl.h` declares `SWIFT_CC(swift)`, and the assembly that calls a Swift closure on the
# kernel stack, which C cannot declare.
SILGEN_NAME='@_silgen_name'
SILGEN_NAME_FILES='Kernel/Core/Concurrency/KernelExecutor.swift Kernel/Arch/aarch64/Threads/Machine+Abandon.swift'

# Interrupts are first unmasked in one place, after the handler has its devices: defined by
# `Machine` (and declared by the stub Arch), called by the interrupt path. After that only a typed
# domain's own code masks them for a span and unmasks them after it: around its arena's changes,
# and at a preemption while it yields; and an idle core masks them across giving the kernel lock up
# and its wait, so no signal is lost between the two.
UNMASK_INTERRUPTS='(^|[^A-Za-z0-9_])unmaskInterrupts([^A-Za-z0-9_]|$)'
UNMASK_INTERRUPTS_FILES="Kernel/Arch/aarch64/Machine/Machine.swift Kernel/Core/Interrupts/InterruptPath.swift \
Kernel/Core/Domains/OwnCode.swift Kernel/Core/Threads/KernelLock.swift Kernel/Arch/host-stub/Machine/Machine.swift"

# The interrupt handler's entry point runs only when the CPU takes an interrupt: the vector table
# calls it, and no Swift code but its definition names it. Called from thread context, the handler
# would race itself for its devices. Checked in Swift files; the assembly that calls it is not.
KERNEL_INTERRUPT='(^|[^A-Za-z0-9_])kernelInterrupt([^A-Za-z0-9_]|$)'
KERNEL_INTERRUPT_FILES='Kernel/Core/Interrupts/InterruptPath.swift'

# The platform's assumptions are named only where they are used: by the early console, the firmware
# call, the device inventory, which keeps the early console's registers from being handed out, and
# the CPU layer's memory, which maps those registers before the console opens.
# Checked in the kernel's Swift files outside the platform's own directory.
PLATFORM_MEMBER='(^|[^A-Za-z0-9_])Platform\.'
PLATFORM_DIR=Kernel/Platforms

# The machine's Arch, and the stub of its interface the hosted-seam check builds against.
MACHINE_ARCH_DIR=Kernel/Arch/aarch64
STUB_ARCH_DIR=Kernel/Arch/host-stub
PLATFORM_MEMBER_FILES="Kernel/Drivers/Serial/EarlyConsole.swift Kernel/Arch/aarch64/Machine/PSCI.swift \
Kernel/Drivers/Discovery/DeviceInventory.swift Kernel/Arch/aarch64/Memory/Machine+Memory.swift"

# The files whose code may say `unsafe`: each is a small type with a safe surface
# (invariant 5). Comments are not code; the tests are not the kernel.
# In a program: its allocation hooks, its input and output hooks, the words it was started with, and the one that
# gives a block back twice on purpose.
# The firmware boundary calls the UEFI tables, reads the boot volume, lends buffers and decodes the map.
UNSAFE_FILES="Loader/EFI/Firmware.swift Loader/EFI/Volume.swift Loader/EFI/Pages.swift Loader/EFI/MemoryMap.swift \
Kernel/Drivers/MMIO/Register.swift Kernel/Drivers/Virtio/SplitQueue.swift Kernel/Support/Formatting/ByteSink.swift \
Kernel/Arch/aarch64/Machine/CompilerRuntimeCheck.swift Kernel/Arch/aarch64/Machine/DeviceTreeBlob.swift \
Kernel/Core/Interrupts/InterruptPath.swift Kernel/Arch/aarch64/Memory/IdentityTableMemory.swift \
Kernel/Arch/aarch64/Memory/KernelMemory.swift Kernel/Support/Memory/PageFrameAllocator.swift \
Kernel/Support/Memory/Heap.swift Kernel/Support/Memory/BlockHeap.swift Kernel/Support/Box/BoxHeap.swift \
Runtime/Swift/heap.swift Runtime/Swift/output.swift Runtime/Swift/OutputBuffer.swift Runtime/Swift/CommandLine.swift \
Runtime/Swift/input.swift Runtime/Swift/StandardInput.swift Runtime/Swift/StandardError.swift \
Tests/Guest/Programs/Runtime/doublefree.swift \
Kernel/Core/Memory/KernelHeap.swift Kernel/Core/Threads/Scheduler.swift \
Kernel/Core/Concurrency/KernelExecutor.swift Kernel/Core/Concurrency/KernelClock.swift \
Kernel/Core/Concurrency/RuntimeSupport.swift Kernel/Arch/aarch64/Memory/MappedBytes.swift \
Kernel/Arch/aarch64/Box/BoxRegisters.swift Kernel/Core/Domains/DomainArena.swift \
Kernel/Core/Domains/DomainRegistry.swift Kernel/someOS/KernelLink.swift Kernel/someOS/TaskWaker.swift \
Kernel/someOS/ChannelWait.swift Kernel/someOS/Receiver.swift Kernel/someOS/DeviceRegisters.swift \
Kernel/Arch/aarch64/Threads/Machine+Abandon.swift \
Kernel/Core/Domains/OwnCode.swift Kernel/Core/Domains/LentGrant.swift Kernel/Core/Threads/Scheduler+Cores.swift \
Kernel/Core/Memory/KernelHeap+RuntimeHooks.swift Kernel/someOS/PageBuffer.swift"

# The two copies of the machine QEMU emulates: the Makefile's, and the boot test's own for runs
# outside make. Each is read from its assignment.
MACHINE_FLAGS_FILE=Makefile
MACHINE_FLAGS_ASSIGNMENT='QEMU_MACHINE_FLAGS := '
MACHINE_FLAGS_COPY_FILE=Tests/Boot/boot-test.sh
MACHINE_FLAGS_COPY_ASSIGNMENT='DEFAULT_MACHINE_FLAGS='

# The three copies of the most cores the kernel takes, each read from its definition: the
# assembly's and the linker script's `MAX_CORES`, and the count of Support's `PerCore`, which
# `CoreIndex.limit` is.
CORE_LIMIT_ASSEMBLY_FILE=Kernel/Arch/aarch64/include/CPUState.h
CORE_LIMIT_LINKER_FILE=Kernel/Arch/aarch64/Boot/kernel.ld
CORE_LIMIT_SWIFT_FILE=Kernel/Support/Cores/PerCore.swift

# Sources that exist to break the rules and must fail to compile (`make test-fixture`). The
# confinement and single-owner checks leave them out.
REJECTED_SOURCES_DIR=Tests/Build/Rejected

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
# scripts, the Makefile and the rule files it includes, and the package manifest. Build output is not source.
source_files() {
    {
        find Kernel System Libraries Protocols Domains Commands Runtime Tests Tools Loader/EFI Loader/Support \
            Loader/Tests -type f \
            \( -name '*.swift' -o -name '*.S' -o -name '*.h' \
            -o -name '*.modulemap' -o -name '*.ld' -o -name '*.sh' \)
        echo Makefile
        find mk -type f -name '*.mk'
        echo Package.swift
    } | grep -vx "$THIS_FILE" | sort
}

swift_files_in() {
    find "$1" -type f -name '*.swift' 2>/dev/null | sort
}

# Core's Swift files, in each of its folders.
core_swift_files() {
    for folder in $CORE_FOLDERS; do
        swift_files_in "$folder"
    done
}

# The source files a confinement or single-owner check reads: all of them but the rejected sources.
confined_files() {
    source_files | grep -v "^$REJECTED_SOURCES_DIR/"
}

# The Swift files a confinement check reads: all of them but the rejected sources.
confined_swift_files() {
    confined_files | grep '\.swift$'
}

# The kernel's Swift files outside the platform's directory.
platform_user_files() {
    swift_files_in Kernel | grep -v "^$PLATFORM_DIR/"
    swift_files_in System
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

    for file in $(confined_files | grep -v "^$ADDRESS_SAMPLE_DIR/"); do
        if [ "$file" != "$owner" ]; then
            for location in $(find_hex_value "$file" "$value"); do
                report "$location" "$description belongs to $owner"
            done
        fi
    done
}

# Reports every line matching a pattern in a file that is not on the list. The files searched are
# those the command named by the fourth argument prints, by default `confined_files`.
check_confined() {
    pattern="$1"
    allowed_files="$2"
    description="$3"
    files_command="${4:-confined_files}"

    for file in $($files_command); do
        if ! is_listed "$file" "$allowed_files"; then
            for line in $(grep -nE "$pattern" "$file" | cut -d: -f1); do
                report "$file:$line" "$description"
            done
        fi
    done
}

# MARK: - Swift first

# Check guest implementation files even before the build lists them. Keep exceptions
# specific so a new source beside an existing adapter still gets reviewed.
implementations=$(find Kernel System Loader/EFI Loader/Support Domains Protocols Libraries Commands Runtime Tests/Guest \
    \( -type f -o -type l \) \( -iname '*.c' -o -iname '*.cc' -o -iname '*.cpp' -o -iname '*.cxx' \)) || exit 2
while IFS= read -r file; do
    case "$file" in
        '') continue ;;
        # EL0 exercises for the C ABI, with and without picolibc.
        Tests/Guest/Programs/Scheduling/flooder.c|Tests/Guest/Programs/Scheduling/fpstate.c|\
        Tests/Guest/Programs/Memory/grower.c|Tests/Guest/Programs/Memory/heapedge.c|\
        Tests/Guest/Programs/Runtime/hello.c|Tests/Guest/Programs/Memory/recycler.c|\
        Tests/Guest/Programs/Runtime/primes.c) continue ;;
        # The calls on a pipe themselves, with the refusals and short counts a Swift program never sees.
        Tests/Guest/Programs/Runtime/pipeend.c) continue ;;
        # The two C runtime profiles.
        Runtime/C/start.c|Runtime/Picolibc/start.c|Runtime/Picolibc/console.c|Runtime/Picolibc/system.c) continue ;;
        # The entry of Swift executables, which makes the trap calls.
        Runtime/Swift/start.c) continue ;;
    esac
    report "$file" "use Embedded Swift or document the exception and list this file in $THIS_FILE"
done <<EOF
$implementations
EOF

# MARK: - Layers

import_violations=$(
    check_imports Loader/Support ""
    check_imports Loader/EFI ""
    check_imports Kernel/Support "$SUPPORT_IMPORTS"
    check_imports Kernel/Platforms "$PLATFORM_IMPORTS"
    check_imports Kernel/Arch "$ARCH_IMPORTS"
    check_imports Kernel/Drivers "$DRIVERS_IMPORTS"
    for folder in $CORE_FOLDERS; do
        check_imports "$folder" "$CORE_IMPORTS"
    done
    check_imports Kernel/someOS "$SOMEOS_IMPORTS"
    check_imports Libraries "$LIBRARY_IMPORTS"
    check_imports Protocols "$PROTOCOL_IMPORTS"
)
if [ -n "$import_violations" ]; then
    echo "$import_violations"
    violations=$((violations + $(echo "$import_violations" | wc -l)))
fi

for file in $(core_swift_files); do
    for line in $(grep -nE '(struct|enum|class|extension)[[:space:]]+[[:alnum:]_]+[[:space:]]*:[[:space:]]*DomainProgram' "$file" | cut -d: -f1); do
        report "$file:$line" "compile domain programs outside Core under the domain rules"
    done
    for word in $CORE_FORBIDDEN_WORDS; do
        for line in $(grep -nw "$word" "$file" | cut -d: -f1); do
            report "$file:$line" "Core names the bottom-layer type $word"
        done
    done

    for line in $(grep -nE "$ASSEMBLY_SYMBOL_PATTERN" "$file" | cut -d: -f1); do
        report "$file:$line" "Core names an assembly symbol (arch_...)"
    done
done

# System code may name a bundled program, but machine operations stay in the kernel.
for file in $(swift_files_in System); do
    for line in $(sed 's|//.*||' "$file" | grep -nw 'Machine' | cut -d: -f1); do
        report "$file:$line" "System reaches Machine directly"
    done
done

for file in $(swift_files_in Protocols); do
    for word in $PROTOCOL_FORBIDDEN_WORDS; do
        for line in $(grep -nw "$word" "$file" | grep -v '^[0-9]*:[[:space:]]*//' | cut -d: -f1); do
            report "$file:$line" "a protocol names $word, which only someOS and the kernel may"
        done
    done
done

for file in $(core_swift_files) $(swift_files_in Kernel/Support); do
    for line in $(grep -nE "$HOST_CONDITION_PATTERN" "$file" | cut -d: -f1); do
        report "$file:$line" "conditional compilation on the host system"
    done
done

# MARK: - The MMIO fence

check_confined "$REGISTER_FROM_ADDRESS" "$REGISTER_FROM_ADDRESS_FILES" \
    "only MMIORegion makes a Register from an address"
check_confined "$REGION_FROM_ADDRESSES" "$REGION_FROM_ADDRESSES_FILES" \
    "only the early console and a claimed device make an MMIORegion"
check_confined "$LINE_FROM_ID" "$LINE_FROM_ID_FILES" "only a claimed device makes an InterruptLine"
check_confined "$RUNTIME_HOOK" "$RUNTIME_HOOK_FILES" "only the kernel heap defines the runtime's allocation hooks"
check_confined "$HEAP_ENTRY" "$HEAP_ENTRY_FILES" "only the runtime's hooks allocate from the kernel heap directly"
check_confined "$OUTPUT_HOOK" "$OUTPUT_HOOK_FILES" "only the input and the output of the Swift programs define the hooks readLine and print call"
check_confined "$CONCURRENCY_RUNTIME_NAME" "$CONCURRENCY_RUNTIME_NAME_FILES" \
    "only RuntimeSupport.swift defines the C names the concurrency runtime calls"
check_confined "$SILGEN_NAME" "$SILGEN_NAME_FILES" \
    "only the executor's hook and the kernel-stack call are named with @_silgen_name"
check_confined "$VOLATILE_FROM_ADDRESS" "$VOLATILE_FROM_ADDRESS_FILES" \
    "only a register, a driver domain's device registers and a virtio queue's rings make a volatile access from an address"
check_confined "$POINTER_FROM_ADDRESS" "$POINTER_FROM_ADDRESS_FILES" \
    "only the listed kernel memory views, page buffers and EFI memory adapters make pointers from addresses"
check_confined 'stealForPanic' "$STEAL_FOR_PANIC_FILES" "stealForPanic is used only by panic"

# MARK: - The boot authority

check_confined "$TAKE_ONCE" "$TAKE_ONCE_FILES" "only kernelMain takes the boot authority (takeOnce)"

# MARK: - The interrupt path

check_confined "$NONISOLATED_UNSAFE" "$NONISOLATED_UNSAFE_FILES" \
    "only the interrupt path's devices, the kernel heap's state, the run queue, the executor's queue, the clock's sleepers, the domains' registry, how a domain's job was abandoned and someOS's kernel link are exempted with nonisolated(unsafe)"
check_confined "$UNMASK_INTERRUPTS" "$UNMASK_INTERRUPTS_FILES" \
    "only the interrupt path unmasks interrupts, and a domain's own code after a span it masked"
check_confined "$SWITCH_ROUTINES" "$SWITCH_ROUTINES_FILES" \
    "only Machine calls the context routines" confined_swift_files
check_confined "$SWITCH_CONTEXT" "$SWITCH_CONTEXT_FILES" \
    "only the scheduler makes, adopts and switches thread contexts" confined_swift_files
check_confined "$KERNEL_INTERRUPT" "$KERNEL_INTERRUPT_FILES" \
    "only the vector table calls kernelInterrupt; Swift code does not" confined_swift_files

# MARK: - The platform's assumptions

check_confined "$PLATFORM_MEMBER" "$PLATFORM_MEMBER_FILES" \
    "only the early console, the firmware call and the device inventory name the platform's assumptions (Platform.)" \
    platform_user_files

# MARK: - Unsafe code

for file in $(swift_files_in Kernel) $(swift_files_in System) $(swift_files_in Loader/EFI) $(swift_files_in Loader/Support) \
    $(swift_files_in Commands) $(swift_files_in Runtime) $(swift_files_in Tests/Guest); do
    if ! is_listed "$file" "$UNSAFE_FILES"; then
        for line in $(sed 's|//.*||' "$file" | grep -nw 'unsafe' | cut -d: -f1); do
            report "$file:$line" "unsafe code outside the files listed in UNSAFE_FILES of $THIS_FILE"
        done
    fi
done

# MARK: - The machine flags

machine_flags=$(sed -n "s/^$MACHINE_FLAGS_ASSIGNMENT//p" "$MACHINE_FLAGS_FILE")
machine_flags_copy=$(sed -n "s/^$MACHINE_FLAGS_COPY_ASSIGNMENT'\(.*\)'\$/\1/p" "$MACHINE_FLAGS_COPY_FILE")
machine_flags_copy_line=$(grep -n "^$MACHINE_FLAGS_COPY_ASSIGNMENT" "$MACHINE_FLAGS_COPY_FILE" | cut -d: -f1)

if [ -z "$machine_flags" ] || [ -z "$machine_flags_copy" ]; then
    report "$MACHINE_FLAGS_COPY_FILE" "cannot find \"$MACHINE_FLAGS_ASSIGNMENT\" in $MACHINE_FLAGS_FILE or \
\"$MACHINE_FLAGS_COPY_ASSIGNMENT'...'\" here; update $THIS_FILE to match"
elif [ "$machine_flags" != "$machine_flags_copy" ]; then
    report "$MACHINE_FLAGS_COPY_FILE:$machine_flags_copy_line" "the machine flags differ from QEMU_MACHINE_FLAGS in \
$MACHINE_FLAGS_FILE"
fi

# MARK: - The core limit

core_limit_assembly=$(sed -n 's/^[[:space:]]*\.equ[[:space:]]*MAX_CORES,[[:space:]]*\([0-9][0-9]*\)$/\1/p' \
    "$CORE_LIMIT_ASSEMBLY_FILE")
core_limit_linker=$(sed -n 's/^MAX_CORES = \([0-9][0-9]*\);$/\1/p' "$CORE_LIMIT_LINKER_FILE")
core_limit_swift=$(sed -n 's/^public typealias PerCore<.*> = InlineArray<\([0-9][0-9]*\), Element>$/\1/p' \
    "$CORE_LIMIT_SWIFT_FILE")

if [ -z "$core_limit_assembly" ] || [ -z "$core_limit_linker" ] || [ -z "$core_limit_swift" ]; then
    report "$CORE_LIMIT_SWIFT_FILE" "cannot find MAX_CORES in $CORE_LIMIT_ASSEMBLY_FILE or $CORE_LIMIT_LINKER_FILE, \
or PerCore's count here; update $THIS_FILE to match"
elif [ "$core_limit_assembly" != "$core_limit_swift" ] || [ "$core_limit_linker" != "$core_limit_swift" ]; then
    report "$CORE_LIMIT_SWIFT_FILE" "the core limit differs: $core_limit_swift here, $core_limit_assembly in \
$CORE_LIMIT_ASSEMBLY_FILE, $core_limit_linker in $CORE_LIMIT_LINKER_FILE"
fi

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

# MARK: - The stub Arch

# The stub Arch of the hosted-seam check (`Tests/Build/hosted-seam.sh`) declares the machine's
# interface and nothing more: every public name it declares, and every enum case, `aarch64`
# declares too. A name only the stub has would let the modules above build for the host on an
# interface the machine does not give.
declared_names() {
    find "$1" -name '*.swift' -exec sed -nE \
        -e 's/.*public .*(func|var|let|struct|enum|class|protocol|typealias) +([A-Za-z_][A-Za-z0-9_]*).*/\2/p' \
        -e 's/^ *case +([A-Za-z_][A-Za-z0-9_]*).*/\1/p' {} + | sort -u
}

machine_names=$(declared_names "$MACHINE_ARCH_DIR")

for name in $(declared_names "$STUB_ARCH_DIR"); do
    if ! printf '%s\n' "$machine_names" | grep -qx "$name"; then
        report "$STUB_ARCH_DIR" "declares $name, which $MACHINE_ARCH_DIR does not"
    fi
done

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
