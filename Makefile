# Builds the SwiftOS kernel, boots it in QEMU, and runs its tests and lint.
#
# The kernel is five Swift modules compiled with Embedded Swift for bare-metal aarch64: Support,
# Platform, Arch and Drivers are compiled to module files only, and Core, compiled last, generates
# the code of all five into one object. The assembly files are assembled beside it, and ld.lld
# links the lot with Kernel/Arch/aarch64/Boot/kernel.ld, which includes the platform's
# memory-map.ld, into build/kernel.elf, which QEMU's `virt` machine loads directly. Every tool is
# addressed by its full path; nothing relies on PATH except QEMU.

# MARK: - Location

# The directory this Makefile is in, as an absolute path. Read before anything else is included,
# while the last name in MAKEFILE_LIST is this file's. `clean` deletes paths below it, so a make
# started elsewhere with `-f` still cleans this tree and nothing beside it.
override MAKEFILE_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

# MARK: - Tools

# The pinned Swift release. The kernel, the host tests and the formatter all use this toolchain.
SWIFT_VERSION := 6.4.3

# Where the swift.org toolchain is installed. Xcode's Swift has no Embedded standard library for
# bare-metal targets, so it cannot build the kernel.
TOOLCHAIN ?= $(HOME)/Library/Developer/Toolchains/swift-$(SWIFT_VERSION)-RELEASE.xctoolchain

# The toolchain's binaries. A bare `swift-format` on PATH may be an older one that cannot parse
# `unsafe` expressions, so the formatter is addressed by path like the rest.
TOOLCHAIN_BIN := $(TOOLCHAIN)/usr/bin
SWIFTC := $(TOOLCHAIN_BIN)/swiftc
SWIFT := $(TOOLCHAIN_BIN)/swift
SWIFT_FORMAT := $(TOOLCHAIN_BIN)/swift-format
CLANG := $(TOOLCHAIN_BIN)/clang
LINKER := $(TOOLCHAIN_BIN)/ld.lld

# The symbol lister, which the boot test uses to find the zeroed data's probe words in the image.
LLVM_NM := $(TOOLCHAIN_BIN)/llvm-nm

# The disassembler, which test-no-exclusives reads the kernel's instructions with.
LLVM_OBJDUMP := $(TOOLCHAIN_BIN)/llvm-objdump

# The emulator. Found on PATH; override with a full path to use another build.
QEMU ?= qemu-system-aarch64

# The debugger `make debug` suggests: Xcode's lldb, which attaches to QEMU's debugger stub.
LLDB ?= lldb

# MARK: - Target

# The target triple: aarch64, no vendor, no operating system, ELF objects. The toolchain ships an
# Embedded standard library for it (usr/lib/swift/embedded/aarch64-none-none-elf), and the Embedded
# Swift documentation's Raspberry Pi 5 guide builds for the same triple.
TARGET := aarch64-none-none-elf

# MARK: - Platform

# The board the kernel is built for: the directory under Kernel/Platforms that holds what the
# kernel assumes about it before it reads the device tree (the Swift module `Platform`) and the
# board's part of the linker script (`memory-map.ld`). Only one board exists; the variable keeps
# the path in one place.
PLATFORM := QEMUVirt
PLATFORM_DIR := Kernel/Platforms/$(PLATFORM)
MEMORY_MAP_SCRIPT := $(PLATFORM_DIR)/memory-map.ld

# The machine QEMU emulates. `Tests/Boot/boot-test.sh` keeps a copy as its DEFAULT_MACHINE_FLAGS,
# and `make lint` checks that the two are the same text.
# - `-machine virt,gic-version=2`: QEMU picks a GICv2 by default under TCG with up to 8 CPUs
#   (QEMU 11.1.4 hw/arm/virt.c, finalize_gic_version_do); saying so keeps a later QEMU from
#   changing the machine under the tests.
# - `-cpu cortex-a72`: under TCG the default CPU of `virt` is a 32-bit cortex-a15 (QEMU 11.1.4
#   hw/arm/virt.c, virt_get_default_cpu_type).
# - `-accel tcg`: the same emulated machine on any host.
# - `virt` defaults to secure=off and virtualization=off, so the CPU has no EL3 or EL2 and the
#   kernel starts at EL1 (QEMU 11.1.4 docs/system/arm/virt.rst, "Machine-specific options").
QEMU_MACHINE_FLAGS := -machine virt,gic-version=2 -accel tcg -cpu cortex-a72 -smp 1 -m 128M -display none -monitor none

# The port QEMU's debugger stub listens on, on localhost only, for `make debug`.
GDB_PORT ?= 1234

# MARK: - Sources and output

# Where build output goes, relative to the repository root. The self-test kernels are built into
# their own directories below it. Assigned here rather than taken from the environment, because
# `make clean` deletes it: only a value given on the command line replaces it (or one in MAKEFLAGS,
# which make reads as the command line), as the self-test builds do, and `clean` checks that value
# before it deletes anything (CLEANABLE_BUILD_DIR below).
BUILD_DIR := build

# `make -e` would let the environment replace BUILD_DIR after all.
ifeq ($(origin BUILD_DIR),environment override)
$(error BUILD_DIR may not come from the environment; give it on the command line instead)
endif

KERNEL := $(BUILD_DIR)/kernel.elf
LINKER_SCRIPT := Kernel/Arch/aarch64/Boot/kernel.ld
ARCH_INCLUDE_DIR := Kernel/Arch/aarch64/include

SUPPORT_SOURCES := $(shell find Kernel/Support -name '*.swift' 2>/dev/null | sort)
PLATFORM_SOURCES := $(shell find $(PLATFORM_DIR) -name '*.swift' 2>/dev/null | sort)
ARCH_SOURCES := $(shell find Kernel/Arch/aarch64 -name '*.swift' 2>/dev/null | sort)
DRIVERS_SOURCES := $(shell find Kernel/Drivers -name '*.swift' 2>/dev/null | sort)
CORE_SOURCES := $(shell find Kernel/Core -name '*.swift' 2>/dev/null | sort)
ASSEMBLY_SOURCES := $(shell find Kernel/Arch/aarch64 -name '*.S' 2>/dev/null | sort)
ARCH_HEADERS := $(ARCH_INCLUDE_DIR)/ArchAssembly.h $(ARCH_INCLUDE_DIR)/module.modulemap
ASSEMBLY_HEADERS := $(ARCH_INCLUDE_DIR)/CPUState.h

# Each module file goes into a directory of its own, so a module's search path can hold exactly the
# modules it may import and no others.
SUPPORT_MODULE_DIR := $(BUILD_DIR)/modules/Support
PLATFORM_MODULE_DIR := $(BUILD_DIR)/modules/Platform
ARCH_MODULE_DIR := $(BUILD_DIR)/modules/Arch
DRIVERS_MODULE_DIR := $(BUILD_DIR)/modules/Drivers
SUPPORT_MODULE := $(SUPPORT_MODULE_DIR)/Support.swiftmodule
PLATFORM_MODULE := $(PLATFORM_MODULE_DIR)/Platform.swiftmodule
ARCH_MODULE := $(ARCH_MODULE_DIR)/Arch.swiftmodule
DRIVERS_MODULE := $(DRIVERS_MODULE_DIR)/Drivers.swiftmodule
CORE_OBJECT := $(BUILD_DIR)/objects/Core.o
ASSEMBLY_OBJECTS := $(patsubst %.S,$(BUILD_DIR)/objects/%.o,$(ASSEMBLY_SOURCES))

# The Drivers module is compiled only when it has sources; swiftc refuses an empty module.
LIBRARY_MODULES := $(SUPPORT_MODULE) $(PLATFORM_MODULE) $(ARCH_MODULE) $(if $(DRIVERS_SOURCES),$(DRIVERS_MODULE))

# One file per build step that lists what the step is made from: its tool, its flags and its
# inputs, one word per line. A step depends on its list, and the list is rewritten only when it
# changes, so a source that is deleted or added, or a changed flag, rebuilds the step. The sources
# alone cannot do that: a deleted file simply stops being a prerequisite, and the old output looks
# up to date. Core's list names the modules it compiles against, and the kernel's names the objects
# it links. make 3.81 compares times to the whole second, so a change made in the same second as
# the last build is not seen; a script waits one second after a build before it changes anything.
INPUT_LISTS_DIR := $(BUILD_DIR)/input-lists
SUPPORT_INPUT_LIST := $(INPUT_LISTS_DIR)/Support.list
PLATFORM_INPUT_LIST := $(INPUT_LISTS_DIR)/Platform.list
ARCH_INPUT_LIST := $(INPUT_LISTS_DIR)/Arch.list
DRIVERS_INPUT_LIST := $(INPUT_LISTS_DIR)/Drivers.list
CORE_INPUT_LIST := $(INPUT_LISTS_DIR)/Core.list
ASSEMBLY_INPUT_LIST := $(INPUT_LISTS_DIR)/assembly.list
KERNEL_INPUT_LIST := $(INPUT_LISTS_DIR)/kernel.list

# write-input-list: the recipe of an input list. Writes the words of $(1) to the target, one per
# line, and replaces the target only when that differs from what it holds, so the list's time
# changes exactly when its contents do.
define write-input-list
	@mkdir -p $(dir $@)
	@printf '%s\n' $(1) > $@.new
	@if cmp -s $@.new $@; then rm -f $@.new; else mv $@.new $@; fi
endef

# A comma and a space, for function arguments and values that must contain one.
comma := ,
empty :=
space := $(empty) $(empty)

# probe-address: the address of the symbol $(2) in the image $(1), as "0x" and 16 hexadecimal
# digits, read with llvm-nm when the recipe that uses it runs; empty when there is no such symbol.
probe-address = $(shell $(LLVM_NM) $(1) 2>/dev/null | awk '$$3 == "$(2)" { print "0x" $$1 }')

# poison-probe: the boot test's options that have QEMU's loader device fill the 8-byte word at the
# symbol $(2) of the image $(1) with ones before the CPU starts. Stops make when the image has no
# such symbol.
poison-probe = $(if $(call probe-address,$(1),$(2)),--qemu-arg -device --qemu-arg \
	loader$(comma)addr=$(call probe-address,$(1),$(2))$(comma)data=$(PROBE_POISON)$(comma)data-len=$(PROBE_POISON_BYTES), \
	$(error no symbol $(2) in $(1)))

# The build directory as `clean` may delete it, as an absolute path below this Makefile's
# directory. BUILD_DIR must be `build` itself or a relative path below it, one word, with no `.` or
# `..` component and no single quote (the recipe quotes it), and the Makefile's directory must be
# one absolute word with no single quote. Anything else stops make with an error when `clean`'s
# recipe is expanded, which make does before it runs or prints a command, so `make -n clean`
# refuses too. `override` keeps the command line from replacing the check itself.
override BUILD_DIR_IS_CLEANABLE = $(and \
	$(filter 1,$(words $(BUILD_DIR))), \
	$(filter build build/%,$(BUILD_DIR)), \
	$(if $(filter . ..,$(subst /, ,$(BUILD_DIR))),,yes), \
	$(if $(findstring ',$(BUILD_DIR)),,yes), \
	$(filter 1,$(words $(MAKEFILE_DIR))), \
	$(filter /%,$(MAKEFILE_DIR)), \
	$(if $(findstring ',$(MAKEFILE_DIR)),,yes))
override CLEANABLE_BUILD_DIR = $(if $(BUILD_DIR_IS_CLEANABLE),$(MAKEFILE_DIR)/$(BUILD_DIR),$(error \
	refusing to clean BUILD_DIR='$(BUILD_DIR)': it must be build or a relative path below build))

# MARK: - Flags

# Compile-time conditions for Core's self-test variants, such as -DSELFTEST_PANIC. Empty for the
# normal kernel; the test targets set it for the kernels they build.
SELFTEST_DEFINES ?=

# The Swift flags every kernel module is compiled with, the same for all five. Search paths are
# not among them: each module gets its own, below.
# - Embedded Swift and the Volatile module for MMIO (Embedded Swift documentation, "Learning the
#   basics of Embedded Swift" and "Using Embedded Swift in baremetal mode").
# - Whole-module optimization, Swift 6 mode, size optimization with debug information.
# - -no-allocations: until the kernel has a heap, any allocation is a compile error.
# - Strict memory safety as an error: every unsafe operation must be marked `unsafe`.
# - No stack protector: the kernel provides no __stack_chk_guard or __stack_chk_fail.
# - One section per function, so the linker drops what nothing calls.
# - -mstrict-align: with the MMU off every data access is to Device memory, and QEMU faults an
#   unaligned one (QEMU 11.1.4 target/arm/tcg/hflags.c, aprofile_require_alignment).
# - -ffreestanding: no C library behind the imported headers.
SWIFT_FLAGS := \
	-target $(TARGET) \
	-enable-experimental-feature Embedded \
	-enable-experimental-feature Volatile \
	-wmo -parse-as-library -swift-version 6 -Osize -g \
	-no-allocations \
	-strict-memory-safety -Werror StrictMemorySafety \
	-Xfrontend -disable-stack-protector \
	-Xfrontend -function-sections \
	-Xcc -mstrict-align -Xcc -ffreestanding \
	$(SELFTEST_DEFINES)

# Where each module finds the modules it imports: only its own dependencies, so an import across
# the layering fails to build instead of relying on lint. `Synchronization` comes with the
# toolchain and is visible to every module.
# - Support imports nothing from the kernel.
# - Platform sees Support.
# - Arch sees Support, Platform and its own assembly's Clang module, ArchAssembly.
# - Drivers sees Support and Platform. `_Volatile` comes with the toolchain.
# - Core sees Support, Arch and Drivers. It also needs the directories of Platform and of
#   ArchAssembly: Embedded Swift compiles the code of Arch and Drivers inside Core's build, and that
#   code uses both. Lint keeps Core from importing either itself.
SUPPORT_SEARCH_PATHS :=
PLATFORM_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR)
ARCH_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(PLATFORM_MODULE_DIR) -I $(ARCH_INCLUDE_DIR)
DRIVERS_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(PLATFORM_MODULE_DIR)
CORE_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(PLATFORM_MODULE_DIR) -I $(ARCH_MODULE_DIR) -I $(ARCH_INCLUDE_DIR) \
	$(if $(DRIVERS_SOURCES),-I $(DRIVERS_MODULE_DIR))

# The assembler's flags: the same target, with debug line information for the debugger, and the
# directory of CPUState.h, the constants the assembly files share.
ASSEMBLY_FLAGS := -target $(TARGET) -g -I $(ARCH_INCLUDE_DIR)

# The linker's flags: a static image with no C library, unused sections dropped, laid out by the
# linker script. `-L` is where the script's `INCLUDE memory-map.ld` finds the platform's part. No
# option tolerates an undefined symbol.
LINKER_FLAGS := -static -nostdlib --gc-sections -L $(PLATFORM_DIR) -T $(LINKER_SCRIPT) -Map=$(BUILD_DIR)/kernel.map

# MARK: - Tests

# Seconds a boot that should pass or panic may take before it counts as a hang. A boot takes
# under one second.
BOOT_TIMEOUT_SECONDS := 10

# Seconds the deliberately hanging kernel runs before the timeout ends it.
HANG_TIMEOUT_SECONDS := 3

BOOT_TEST := Tests/Boot/boot-test.sh
EXCEPTION_LOG_CHECK := Tests/Boot/check-exception-log.sh
HARNESS_SELF_TEST := Tests/Boot/harness-self-test.sh
BUILD_SYSTEM_TEST := Tests/Build/build-system-test.sh
SOURCE_CHECKS := Tests/Lint/source-checks.sh

# Sources that must not compile with the kernel's flags against the kernel's modules. Each starts
# with a line `// expect-error: <text>`, and test-fixture requires the compiler to fail with <text>.
REJECTED_SOURCES_DIR := Tests/Build/Rejected
REJECTED_SOURCES := $(sort $(wildcard $(REJECTED_SOURCES_DIR)/*.swift $(REJECTED_SOURCES_DIR)/Drivers/*.swift))

# The start of a rejected source's first line, before the error it must fail with.
EXPECTED_ERROR_PREFIX := // expect-error:

# The reason the deliberately panicking kernel gives: the text of its `panic` call in
# Kernel/Core/Boot/KernelMain.swift. test-panic accepts this panic and no other.
SELFTEST_PANIC_REASON := deliberate panic for the boot test

# The start of the line every kernel prints once Swift runs, before its self-test variant ends it:
# `kernelMain` in Kernel/Core/Boot/KernelMain.swift. test-hang requires it, so a kernel that hangs
# before it reaches Swift does not pass for the deliberate halt.
BANNER_LINE_START := SwiftOS: running on

# The start of the panic line of the deliberate trap: `Fault.reason` for a failed run-time check, in
# Kernel/Arch/aarch64/Exceptions/Fault.swift, then the start of its details. test-trap requires it.
TRAP_PANIC_LINE_START := SwiftOS: PANIC: a run-time check failed: pc 0x

# The end of that line: the syndrome of `BRK #1`, exception class 0x3C with comment 1, which the
# Swift compiler emits for a failed run-time check (observed with Swift 6.4.3).
TRAP_PANIC_LINE_END := syndrome 0x00000000f2000001

# The half line the deliberately faulting kernel prints before it faults (`kernelMain`), ending in
# a space, and the start of the panic line of its fault: `Fault.reason` for a data abort on a read,
# then the address `Machine.deliberateFaultAddress`. test-fault requires both.
FAULT_HALF_LINE := SwiftOS: about to read$(space)
FAULT_PANIC_LINE_START := SwiftOS: PANIC: data abort reading: address 0xffff000000000000, pc 0x

# The names QEMU's exception log gives the two deliberate faults: a BRK and a data abort (QEMU
# 11.1.4 target/arm/helper.c, arm_log_exception, excnames[EXCP_BKPT] and excnames[EXCP_DATA_ABORT]).
TRAP_EXCEPTION_NAME := Breakpoint
FAULT_EXCEPTION_NAME := Data Abort

# The words of the zeroed data that the normal boot fills with ones before the CPU starts, so that
# its pass proves `_start` cleared them: `arch_zeroed_data_first_probe` and
# `arch_zeroed_data_last_probe` in Kernel/Arch/aarch64/Machine/cpu.S.
ZEROED_DATA_PROBES := arch_zeroed_data_first_probe arch_zeroed_data_last_probe

# What QEMU's loader device writes over each probe: eight bytes of ones.
PROBE_POISON := 0xffffffffffffffff
PROBE_POISON_BYTES := 8

# The mnemonics of every exclusive access and atomic memory instruction, as an extended regular
# expression over llvm-objdump's lower-case mnemonic, which test-no-exclusives refuses in the
# kernel (Arm DDI 0487 M.d):
# - Load-Exclusive and Store-Exclusive in every size and as pairs, privileged or not: LDXR, LDAXR,
#   STXR, STLXR and their B and H forms, LDXP, LDAXP, STXP, STLXP, LDTXR, STTXR (C3.2.9, C3.2.10);
# - the atomic instructions (C3.2.17): compare-and-swap (CAS…), swap (SWP…), read-check-write
#   (RCW…), and the atomic operations LDADD…, LDCLR…, LDEOR…, LDSET…, LDSMAX…, LDSMIN…, LDUMAX…,
#   LDUMIN…, their floating-point and unprivileged forms, and their ST… aliases.
# With the MMU off every data access is to Device memory (D8.2.12.1), where the architecture does
# not guarantee an exclusive access works (B2.12.2). QEMU performs them on any memory, so only the
# disassembly can show the kernel holds none.
EXCLUSIVE_MNEMONICS := ^((ld|st)(a|l)?t?x(r[bh]?|p)|cas[a-z]*|swp[a-z]*|rcw[a-z]*|(ld|st)t?(add|clr|eor|set|smax|smin|umax|umin|fadd|fmax|fmin|bfadd|bfmax|bfmin)[a-z]*)$$

# The boot test starts QEMU with the same binary and machine as `make run`.
export QEMU QEMU_MACHINE_FLAGS

# MARK: - Main targets

.DEFAULT_GOAL := build
.PHONY: build run test debug lint tools clean check-tools FORCE
.PHONY: test-harness test-host test-fixture test-boot test-panic test-hang test-trap test-fault test-no-exclusives
.PHONY: test-build-system

# build: builds the kernel ELF, $(BUILD_DIR)/kernel.elf.
build: $(KERNEL)

# run: boots the kernel in QEMU with its serial port on this terminal.
run: $(KERNEL)
	$(QEMU) $(QEMU_MACHINE_FLAGS) -serial stdio -kernel $(KERNEL)

# test: runs the harness self-test, the host tests, the rejected sources, the boot tests and the
# check of the kernel's instructions, stopping at the first failure.
test:
	@$(MAKE) --no-print-directory test-harness
	@$(MAKE) --no-print-directory test-host
	@$(MAKE) --no-print-directory test-fixture
	@$(MAKE) --no-print-directory test-boot
	@$(MAKE) --no-print-directory test-panic
	@$(MAKE) --no-print-directory test-hang
	@$(MAKE) --no-print-directory test-trap
	@$(MAKE) --no-print-directory test-fault
	@$(MAKE) --no-print-directory test-no-exclusives

# debug: boots QEMU halted at reset, waiting for a debugger on localhost:$(GDB_PORT).
# The attach command tells lldb that the image sits at its link addresses (`--slide 0`); without
# that, a breakpoint by name resolves but never stops. `-K false` puts the breakpoint on the
# function's first instruction, before the prologue, so `sp` still equals `__stack_top` there.
# lldb wants the module as an absolute path or a bare file name, not a relative path. The path is
# quoted for the shell, and for lldb inside the `-o` command.
debug: $(KERNEL)
	@echo "QEMU is halted at reset. Attach with:"
	@echo "    $(LLDB) '$(abspath $(KERNEL))' -o 'gdb-remote localhost:$(GDB_PORT)' \\"
	@echo "        -o 'target modules load --file \"$(abspath $(KERNEL))\" --slide 0' \\"
	@echo "        -o 'breakpoint set -n kernelMain -K false' -o 'continue'"
	$(QEMU) $(QEMU_MACHINE_FLAGS) -serial stdio -S -gdb tcp:localhost:$(GDB_PORT) -kernel $(KERNEL)

# lint: checks formatting with the toolchain's swift-format, then the source tree's rules.
lint: check-tools
	$(SWIFT_FORMAT) lint --strict --configuration .swift-format -r Kernel Tests Package.swift
	sh $(SOURCE_CHECKS)

# tools: prints the path and version of every tool the build uses. Installs nothing.
tools: check-tools
	@printf '%-20s %s\n    %s\n' swiftc "$(SWIFTC)" "$$($(SWIFTC) --version 2>&1 | head -n 1)"
	@printf '%-20s %s\n    %s\n' swift-format "$(SWIFT_FORMAT)" "$$($(SWIFT_FORMAT) --version 2>&1 | head -n 1)"
	@printf '%-20s %s\n    %s\n' clang "$(CLANG)" "$$($(CLANG) --version 2>&1 | head -n 1)"
	@printf '%-20s %s\n    %s\n' ld.lld "$(LINKER)" "$$($(LINKER) --version 2>&1 | head -n 1)"
	@printf '%-20s %s\n    %s\n' llvm-nm "$(LLVM_NM)" "$$($(LLVM_NM) --version 2>&1 | sed -n 2p)"
	@printf '%-20s %s\n    %s\n' llvm-objdump "$(LLVM_OBJDUMP)" "$$($(LLVM_OBJDUMP) --version 2>&1 | sed -n 2p)"
	@printf '%-20s %s\n    %s\n' qemu-system-aarch64 "$$(command -v $(QEMU))" "$$($(QEMU) --version 2>&1 | head -n 1)"

# clean: removes all build output, the kernel's and the host tests', after checking BUILD_DIR.
clean:
	rm -rf '$(CLEANABLE_BUILD_DIR)' '$(MAKEFILE_DIR)/.build'

# MARK: - Test steps

# test-harness: runs the boot test and the exception-log check against a fake QEMU, to show that
# they tell every outcome apart.
test-harness:
	sh $(HARNESS_SELF_TEST) $(BUILD_DIR)/harness-self-test

# test-host: runs the Support module's unit tests on macOS with the pinned toolchain.
test-host: check-tools
	$(SWIFT) test

# test-fixture: compiles every source in $(REJECTED_SOURCES_DIR) with the kernel's flags against
# the kernel's modules, and requires each to fail with the error its first line names. Each is
# compiled as far as SIL, since ownership errors are found after type checking. Drivers fixtures
# are compiled inside that module so they see the same internal declarations as a real driver.
test-fixture: $(LIBRARY_MODULES) | check-tools
	@mkdir -p $(BUILD_DIR)/fixture
	@if [ -z "$(REJECTED_SOURCES)" ]; then echo "REJECTED SOURCES: none in $(REJECTED_SOURCES_DIR)"; exit 1; fi
	@for source in $(REJECTED_SOURCES); do \
		name=$$(basename "$$source" .swift); \
		log="$(BUILD_DIR)/fixture/$$name.log"; \
		expected=$$(sed -n '1s|^$(EXPECTED_ERROR_PREFIX) ||p' "$$source"); \
		if [ -z "$$expected" ]; then \
			echo "REJECTED SOURCE: $$source must start with \"$(EXPECTED_ERROR_PREFIX) <text>\""; exit 1; \
		fi; \
		case "$$source" in \
			*/Drivers/*) set -- $(DRIVERS_SEARCH_PATHS) -module-name Drivers $(DRIVERS_SOURCES) ;; \
			*) set -- $(CORE_SEARCH_PATHS) -module-name "$$name" ;; \
		esac; \
		if $(SWIFTC) $(SWIFT_FLAGS) "$$@" -emit-sil -o /dev/null \
			"$$source" > "$$log" 2>&1; then \
			echo "REJECTED SOURCE: $$source compiled, but the kernel's flags must reject it"; exit 1; \
		fi; \
		if ! grep -F ": error: " "$$log" | grep -qF -e "$$expected"; then \
			cat "$$log"; \
			echo "REJECTED SOURCE: $$source failed to compile, but not with \"$$expected\""; exit 1; \
		fi; \
		grep -F -e "$$expected" "$$log" | head -n 1; \
		echo "REJECTED SOURCE: $$source rejected with \"$$expected\""; \
	done

# test-boot: boots the normal kernel with its zeroed data's probes filled with ones, expects the
# pass marker, then checks the exception log.
test-boot: $(KERNEL)
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(foreach probe,$(ZEROED_DATA_PROBES),$(call poison-probe,$(KERNEL),$(probe))) \
		$(KERNEL) $(BUILD_DIR)/boot-test/pass
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(BUILD_DIR)/boot-test/pass/qemu.log

# test-panic: boots a kernel built to panic on purpose, and expects that panic and its power-off.
test-panic:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(BUILD_DIR)/selftest-panic SELFTEST_DEFINES=-DSELFTEST_PANIC
	sh $(BOOT_TEST) --expect panic --expect-reason '$(SELFTEST_PANIC_REASON)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-panic/kernel.elf $(BUILD_DIR)/boot-test/panic
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(BUILD_DIR)/boot-test/panic/qemu.log

# test-hang: boots a kernel built to halt on purpose, and expects a hang after the banner with no
# exception taken.
test-hang:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(BUILD_DIR)/selftest-hang SELFTEST_DEFINES=-DSELFTEST_HANG
	sh $(BOOT_TEST) --expect hang --expect-line-start '$(BANNER_LINE_START)' --timeout $(HANG_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-hang/kernel.elf $(BUILD_DIR)/boot-test/hang
	sh $(EXCEPTION_LOG_CHECK) --expect none $(BUILD_DIR)/boot-test/hang/qemu.log

# test-trap: boots a kernel built to fail a run-time check on purpose, and expects the panic line
# of that trap, with the trap's syndrome at its end, then the power-off.
test-trap:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(BUILD_DIR)/selftest-trap SELFTEST_DEFINES=-DSELFTEST_TRAP
	sh $(BOOT_TEST) --expect panic --expect-line-start '$(TRAP_PANIC_LINE_START)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-trap/kernel.elf $(BUILD_DIR)/boot-test/trap
	@if ! grep -F '$(TRAP_PANIC_LINE_START)' $(BUILD_DIR)/boot-test/trap/serial.log | grep -q '$(TRAP_PANIC_LINE_END)$$'; then \
		echo "TRAP LINE: the panic line does not end with \"$(TRAP_PANIC_LINE_END)\""; exit 1; \
	fi
	@echo 'TRAP LINE: the panic line ends with "$(TRAP_PANIC_LINE_END)"'
	sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(TRAP_EXCEPTION_NAME)' $(BUILD_DIR)/boot-test/trap/qemu.log

# test-fault: boots a kernel built to read memory that does not exist, and expects its half line,
# the panic line of the data abort, then the power-off.
test-fault:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(BUILD_DIR)/selftest-fault SELFTEST_DEFINES=-DSELFTEST_FAULT
	sh $(BOOT_TEST) --expect panic --expect-line-start '$(FAULT_HALF_LINE)' \
		--expect-line-start '$(FAULT_PANIC_LINE_START)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-fault/kernel.elf $(BUILD_DIR)/boot-test/fault
	sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(FAULT_EXCEPTION_NAME)' $(BUILD_DIR)/boot-test/fault/qemu.log

# test-no-exclusives: disassembles the normal kernel and fails on any exclusive access or atomic
# memory instruction ($(EXCLUSIVE_MNEMONICS)), printing the function that holds it and the
# instruction's line. Nothing is booted.
test-no-exclusives: $(KERNEL) | check-tools
	@$(LLVM_OBJDUMP) -d --no-show-raw-insn $(KERNEL) > $(BUILD_DIR)/kernel.disassembly
	@if ! awk -F '\t' -v pattern='$(EXCLUSIVE_MNEMONICS)' ' \
		/^[0-9a-f]+ <.*>:$$/ { function_name = $$0; sub(/^[0-9a-f]+ </, "", function_name); sub(/>:$$/, "", function_name) } \
		/^ *[0-9a-f]+:/ && $$2 ~ pattern { print "EXCLUSIVE ACCESS: in " function_name ": " $$0; found = 1 } \
		END { exit found } \
		' $(BUILD_DIR)/kernel.disassembly; then \
		echo "NO EXCLUSIVES: the kernel holds exclusive accesses or atomic memory instructions, which need the MMU"; \
		exit 1; \
	fi
	@echo "NO EXCLUSIVES: the kernel holds no exclusive access and no atomic memory instruction"

# test-build-system: checks the build's own rules in a scratch copy of the tree: rebuilds after a
# deleted source or a changed flag, nothing to do when nothing changed, and `clean`'s refusals.
# Not part of `test`: it builds the kernel several times.
test-build-system:
	sh $(BUILD_SYSTEM_TEST)

# MARK: - Build steps

# check-tools: fails with a clear message when a tool the build needs is missing.
check-tools:
	@for tool in "$(SWIFTC)" "$(SWIFT)" "$(SWIFT_FORMAT)" "$(CLANG)" "$(LINKER)" "$(LLVM_NM)" "$(LLVM_OBJDUMP)"; do \
		if [ ! -x "$$tool" ]; then \
			echo "error: $$tool not found. Install the Swift $(SWIFT_VERSION) release toolchain from swift.org,"; \
			echo "       or point TOOLCHAIN at it:"; \
			echo "       make TOOLCHAIN=/path/to/swift-$(SWIFT_VERSION)-RELEASE.xctoolchain"; \
			exit 1; \
		fi; \
	done
	@if ! command -v $(QEMU) > /dev/null; then \
		echo "error: $(QEMU) not found. Install QEMU, or point QEMU at its binary:"; \
		echo "       make QEMU=/path/to/qemu-system-aarch64"; \
		exit 1; \
	fi

# FORCE: a prerequisite that is always out of date, so every input list is checked on every run.
FORCE:

# The input lists. Each recipe runs every time and replaces its list only when the list changed.
$(SUPPORT_INPUT_LIST): FORCE
	$(call write-input-list,$(SWIFTC) $(SWIFT_FLAGS) $(SUPPORT_SEARCH_PATHS) $(SUPPORT_SOURCES))

$(PLATFORM_INPUT_LIST): FORCE
	$(call write-input-list,$(SWIFTC) $(SWIFT_FLAGS) $(PLATFORM_SEARCH_PATHS) $(PLATFORM_SOURCES))

$(ARCH_INPUT_LIST): FORCE
	$(call write-input-list,$(SWIFTC) $(SWIFT_FLAGS) $(ARCH_SEARCH_PATHS) $(ARCH_SOURCES))

$(DRIVERS_INPUT_LIST): FORCE
	$(call write-input-list,$(SWIFTC) $(SWIFT_FLAGS) $(DRIVERS_SEARCH_PATHS) $(DRIVERS_SOURCES))

$(CORE_INPUT_LIST): FORCE
	$(call write-input-list,$(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) $(CORE_SOURCES) $(LIBRARY_MODULES))

$(ASSEMBLY_INPUT_LIST): FORCE
	$(call write-input-list,$(CLANG) $(ASSEMBLY_FLAGS) $(ASSEMBLY_HEADERS))

$(KERNEL_INPUT_LIST): FORCE
	$(call write-input-list,$(LINKER) $(LINKER_FLAGS) $(MEMORY_MAP_SCRIPT) $(ASSEMBLY_OBJECTS) $(CORE_OBJECT))

# The Swift steps below end with `touch`. swiftc leaves an output file as it is when the new one
# would be identical, and an output older than its prerequisites makes its step run again on every
# later build.

# The Support module: pure logic, compiled with no other kernel module on its search path.
$(SUPPORT_MODULE): $(SUPPORT_SOURCES) $(SUPPORT_INPUT_LIST) Makefile | check-tools
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(SUPPORT_SEARCH_PATHS) -module-name Support \
		-emit-module -emit-module-path $@ $(SUPPORT_SOURCES)
	@touch $@

# The Platform module: what the kernel assumes about the board before it reads the device tree.
$(PLATFORM_MODULE): $(PLATFORM_SOURCES) $(PLATFORM_INPUT_LIST) $(SUPPORT_MODULE) Makefile | check-tools
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(PLATFORM_SEARCH_PATHS) -module-name Platform \
		-emit-module -emit-module-path $@ $(PLATFORM_SOURCES)
	@touch $@

# The Arch module: the CPU layer, calling its assembly through the ArchAssembly Clang module.
$(ARCH_MODULE): $(ARCH_SOURCES) $(ARCH_HEADERS) $(ARCH_INPUT_LIST) $(SUPPORT_MODULE) $(PLATFORM_MODULE) Makefile \
		| check-tools
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(ARCH_SEARCH_PATHS) -module-name Arch \
		-emit-module -emit-module-path $@ $(ARCH_SOURCES)
	@touch $@

# The Drivers module: device drivers and the fenced MMIO access.
$(DRIVERS_MODULE): $(DRIVERS_SOURCES) $(DRIVERS_INPUT_LIST) $(SUPPORT_MODULE) $(PLATFORM_MODULE) Makefile \
		| check-tools
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(DRIVERS_SEARCH_PATHS) -module-name Drivers \
		-emit-module -emit-module-path $@ $(DRIVERS_SOURCES)
	@touch $@

# The Core module, compiled to the kernel's one Swift object: Embedded Swift generates the code of
# every module it imports, and of the standard library, in this step.
$(CORE_OBJECT): $(CORE_SOURCES) $(LIBRARY_MODULES) $(CORE_INPUT_LIST) Makefile | check-tools
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) -module-name Core -c -o $@ $(CORE_SOURCES)
	@touch $@

# One object per assembly file, in a tree that mirrors the sources.
$(BUILD_DIR)/objects/%.o: %.S $(ASSEMBLY_HEADERS) $(ASSEMBLY_INPUT_LIST) Makefile | check-tools
	@mkdir -p $(dir $@)
	$(CLANG) $(ASSEMBLY_FLAGS) -c -o $@ $<

# The kernel image.
$(KERNEL): $(ASSEMBLY_OBJECTS) $(CORE_OBJECT) $(LINKER_SCRIPT) $(MEMORY_MAP_SCRIPT) $(KERNEL_INPUT_LIST)
	$(LINKER) $(LINKER_FLAGS) -o $@ $(ASSEMBLY_OBJECTS) $(CORE_OBJECT)
