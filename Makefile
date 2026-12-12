# Builds the SwiftOS kernel, boots it in QEMU, and runs its tests and lint.
#
# The kernel is four Swift modules compiled with Embedded Swift for bare-metal aarch64: Support,
# Arch and Drivers are compiled to module files only, and Core, compiled last, generates the code
# of all four into one object. The assembly files are assembled beside it, and ld.lld links the lot
# with Kernel/Arch/aarch64/Boot/kernel.ld into build/kernel.elf, which QEMU's `virt` machine loads
# directly. Every tool is addressed by its full path; nothing relies on PATH except QEMU.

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

# The emulator. Found on PATH; override with a full path to use another build.
QEMU ?= qemu-system-aarch64

# The debugger `make debug` suggests: Xcode's lldb, which attaches to QEMU's debugger stub.
LLDB ?= lldb

# MARK: - Target

# The target triple: aarch64, no vendor, no operating system, ELF objects. The toolchain ships an
# Embedded standard library for it (usr/lib/swift/embedded/aarch64-none-none-elf), and the Embedded
# Swift documentation's Raspberry Pi 5 guide builds for the same triple.
TARGET := aarch64-none-none-elf

# The machine QEMU emulates.
# - `-cpu cortex-a72`: under TCG the default CPU of `virt` is a 32-bit cortex-a15 (QEMU 11.1.4
#   hw/arm/virt.c, virt_get_default_cpu_type).
# - `-accel tcg`: the same emulated machine on any host.
# - `virt` defaults to secure=off and virtualization=off, so the CPU has no EL3 or EL2 and the
#   kernel starts at EL1 (QEMU 11.1.4 docs/system/arm/virt.rst, "Machine-specific options").
QEMU_MACHINE_FLAGS := -machine virt -accel tcg -cpu cortex-a72 -smp 1 -m 128M -display none -monitor none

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
ARCH_SOURCES := $(shell find Kernel/Arch/aarch64 -name '*.swift' 2>/dev/null | sort)
DRIVERS_SOURCES := $(shell find Kernel/Drivers -name '*.swift' 2>/dev/null | sort)
CORE_SOURCES := $(shell find Kernel/Core -name '*.swift' 2>/dev/null | sort)
ASSEMBLY_SOURCES := $(shell find Kernel/Arch/aarch64 -name '*.S' 2>/dev/null | sort)
ARCH_HEADERS := $(ARCH_INCLUDE_DIR)/ArchAssembly.h $(ARCH_INCLUDE_DIR)/module.modulemap

# Each module file goes into a directory of its own, so a module's search path can hold exactly the
# modules it may import and no others.
SUPPORT_MODULE_DIR := $(BUILD_DIR)/modules/Support
ARCH_MODULE_DIR := $(BUILD_DIR)/modules/Arch
DRIVERS_MODULE_DIR := $(BUILD_DIR)/modules/Drivers
SUPPORT_MODULE := $(SUPPORT_MODULE_DIR)/Support.swiftmodule
ARCH_MODULE := $(ARCH_MODULE_DIR)/Arch.swiftmodule
DRIVERS_MODULE := $(DRIVERS_MODULE_DIR)/Drivers.swiftmodule
CORE_OBJECT := $(BUILD_DIR)/objects/Core.o
ASSEMBLY_OBJECTS := $(patsubst %.S,$(BUILD_DIR)/objects/%.o,$(ASSEMBLY_SOURCES))

# The Drivers module is compiled only when it has sources; swiftc refuses an empty module.
LIBRARY_MODULES := $(SUPPORT_MODULE) $(ARCH_MODULE) $(if $(DRIVERS_SOURCES),$(DRIVERS_MODULE))

# One file per build step that lists what the step is made from: its tool, its flags and its
# inputs, one word per line. A step depends on its list, and the list is rewritten only when it
# changes, so a source that is deleted or added, or a changed flag, rebuilds the step. The sources
# alone cannot do that: a deleted file simply stops being a prerequisite, and the old output looks
# up to date. Core's list names the modules it compiles against, and the kernel's names the objects
# it links. The lists are brought up to date while make reads this file (MARK: - Input lists).
INPUT_LISTS_DIR := $(BUILD_DIR)/input-lists
SUPPORT_INPUT_LIST := $(INPUT_LISTS_DIR)/Support.list
ARCH_INPUT_LIST := $(INPUT_LISTS_DIR)/Arch.list
DRIVERS_INPUT_LIST := $(INPUT_LISTS_DIR)/Drivers.list
CORE_INPUT_LIST := $(INPUT_LISTS_DIR)/Core.list
ASSEMBLY_INPUT_LIST := $(INPUT_LISTS_DIR)/assembly.list
KERNEL_INPUT_LIST := $(INPUT_LISTS_DIR)/kernel.list
INPUT_LISTS := $(SUPPORT_INPUT_LIST) $(ARCH_INPUT_LIST) $(DRIVERS_INPUT_LIST) $(CORE_INPUT_LIST) \
	$(ASSEMBLY_INPUT_LIST) $(KERNEL_INPUT_LIST)

# The goals that build nothing, so need no input lists: make updates the lists for any other goal.
GOALS_WITHOUT_BUILD := clean lint tools test-host test-fixture test-harness test-build-system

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

# The Swift flags every kernel module is compiled with, the same for all four. Search paths are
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
# the layering fails to build instead of relying on lint.
# - Support imports nothing from the kernel.
# - Arch sees Support and its own assembly's Clang module, ArchAssembly.
# - Drivers sees Support. `_Volatile` comes with the toolchain.
# - Core sees Support, Arch and Drivers. It also needs ArchAssembly's directory: Embedded Swift
#   compiles Arch's code inside Core's build, and that code calls the assembly. Lint keeps Core from
#   importing ArchAssembly itself.
SUPPORT_SEARCH_PATHS :=
ARCH_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(ARCH_INCLUDE_DIR)
DRIVERS_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR)
CORE_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(ARCH_MODULE_DIR) -I $(ARCH_INCLUDE_DIR) \
	$(if $(DRIVERS_SOURCES),-I $(DRIVERS_MODULE_DIR))

# The assembler's flags: the same target, with debug line information for the debugger.
ASSEMBLY_FLAGS := -target $(TARGET) -g

# The linker's flags: a static image with no C library, unused sections dropped, laid out by the
# linker script. No option tolerates an undefined symbol.
LINKER_FLAGS := -static -nostdlib --gc-sections -T $(LINKER_SCRIPT) -Map=$(BUILD_DIR)/kernel.map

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
ALLOCATION_FIXTURE := Tests/Build/AllocatesOnHeap.swift

# The message the compiler gives when -no-allocations rejects the fixture.
ALLOCATION_ERROR := cannot use allocating type

# The reason the deliberately panicking kernel gives: the text of its `panic` call in
# Kernel/Core/Boot/KernelMain.swift. test-panic accepts this panic and no other.
SELFTEST_PANIC_REASON := deliberate panic for the boot test

# The start of the line every kernel prints once Swift runs, before its self-test variant ends it:
# `kernelMain` in Kernel/Core/Boot/KernelMain.swift. test-hang requires it, so a kernel that hangs
# before it reaches Swift does not pass for the deliberate halt.
BANNER_LINE_START := SwiftOS: running on

# The boot test starts QEMU with the same binary and machine as `make run`.
export QEMU QEMU_MACHINE_FLAGS

# MARK: - Tool check

# Every goal but `clean` needs the toolchain and QEMU. The check runs while make reads this file,
# not as a target, so an up-to-date `make -n build` prints nothing and `make -q build` succeeds.
ifneq ($(filter-out clean,$(or $(MAKECMDGOALS),build)),)
MISSING_TOOLS := $(strip $(foreach tool,$(SWIFTC) $(SWIFT) $(SWIFT_FORMAT) $(CLANG) $(LINKER),$(if $(wildcard $(tool)),,$(tool))))
ifneq ($(MISSING_TOOLS),)
$(info error: $(firstword $(MISSING_TOOLS)) not found. Install the Swift $(SWIFT_VERSION) release toolchain)
$(info        from swift.org, or point TOOLCHAIN at it:)
$(info        make TOOLCHAIN=/path/to/swift-$(SWIFT_VERSION)-RELEASE.xctoolchain)
$(error the Swift toolchain is missing)
endif
ifeq ($(shell command -v $(QEMU)),)
$(info error: $(QEMU) not found. Install QEMU, or point QEMU at its binary:)
$(info        make QEMU=/path/to/qemu-system-aarch64)
$(error QEMU is missing)
endif
endif

# MARK: - Input lists

# The input lists are brought up to date here, while make reads this file, rather than by rules:
# a rule would have to run on every build, and then `make -n` would print it and `make -q` would
# call the tree out of date. Only goals that build update them.
#
# First each list's new contents go to `<list>.new`. Then, if any list that already existed
# changed, make waits one second before it replaces the changed lists and touches them: make 3.81
# compares times to the whole second, and a list rewritten in the same second as its step's last
# output would not count as newer, leaving that output stale for good. A list that did not exist
# needs no wait, so a first build does not pay for it.
ifneq ($(filter-out $(GOALS_WITHOUT_BUILD),$(or $(MAKECMDGOALS),build)),)
write-new-input-list = $(shell mkdir -p $(dir $(1)) && printf '%s\n' $(2) > $(1).new)
WRITTEN_INPUT_LISTS := \
	$(call write-new-input-list,$(SUPPORT_INPUT_LIST),$(SWIFTC) $(SWIFT_FLAGS) $(SUPPORT_SEARCH_PATHS) $(SUPPORT_SOURCES)) \
	$(call write-new-input-list,$(ARCH_INPUT_LIST),$(SWIFTC) $(SWIFT_FLAGS) $(ARCH_SEARCH_PATHS) $(ARCH_SOURCES)) \
	$(call write-new-input-list,$(DRIVERS_INPUT_LIST),$(SWIFTC) $(SWIFT_FLAGS) $(DRIVERS_SEARCH_PATHS) $(DRIVERS_SOURCES)) \
	$(call write-new-input-list,$(CORE_INPUT_LIST),$(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) $(CORE_SOURCES) $(LIBRARY_MODULES)) \
	$(call write-new-input-list,$(ASSEMBLY_INPUT_LIST),$(CLANG) $(ASSEMBLY_FLAGS)) \
	$(call write-new-input-list,$(KERNEL_INPUT_LIST),$(LINKER) $(LINKER_FLAGS) $(ASSEMBLY_OBJECTS) $(CORE_OBJECT))
REPLACED_INPUT_LISTS := $(shell \
	changed=''; wait=no; \
	for list in $(INPUT_LISTS); do \
		if cmp -s "$$list.new" "$$list"; then rm -f "$$list.new"; continue; fi; \
		if [ -e "$$list" ]; then wait=yes; fi; \
		changed="$$changed $$list"; \
	done; \
	if [ "$$wait" = yes ]; then sleep 1; fi; \
	for list in $$changed; do mv "$$list.new" "$$list" && touch "$$list"; done)
endif

# MARK: - Main targets

.DEFAULT_GOAL := build
.PHONY: build run test debug lint tools clean
.PHONY: test-harness test-host test-fixture test-boot test-panic test-hang test-build-system

# build: builds the kernel ELF, $(BUILD_DIR)/kernel.elf.
build: $(KERNEL)

# run: boots the kernel in QEMU with its serial port on this terminal.
run: $(KERNEL)
	$(QEMU) $(QEMU_MACHINE_FLAGS) -serial stdio -kernel $(KERNEL)

# test: runs the harness self-test, the host tests, the allocation fixture and the three boot
# tests, stopping at the first failure.
test:
	@$(MAKE) --no-print-directory test-harness
	@$(MAKE) --no-print-directory test-host
	@$(MAKE) --no-print-directory test-fixture
	@$(MAKE) --no-print-directory test-boot
	@$(MAKE) --no-print-directory test-panic
	@$(MAKE) --no-print-directory test-hang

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
lint:
	$(SWIFT_FORMAT) lint --strict --configuration .swift-format -r Kernel Tests Package.swift
	sh $(SOURCE_CHECKS)

# tools: prints the path and version of every tool the build uses. Installs nothing.
tools:
	@printf '%-20s %s\n    %s\n' swiftc "$(SWIFTC)" "$$($(SWIFTC) --version 2>&1 | head -n 1)"
	@printf '%-20s %s\n    %s\n' swift-format "$(SWIFT_FORMAT)" "$$($(SWIFT_FORMAT) --version 2>&1 | head -n 1)"
	@printf '%-20s %s\n    %s\n' clang "$(CLANG)" "$$($(CLANG) --version 2>&1 | head -n 1)"
	@printf '%-20s %s\n    %s\n' ld.lld "$(LINKER)" "$$($(LINKER) --version 2>&1 | head -n 1)"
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
test-host:
	$(SWIFT) test

# test-fixture: checks that a heap allocation does not compile with the kernel's flags.
test-fixture:
	@mkdir -p $(BUILD_DIR)/fixture
	@if $(SWIFTC) $(SWIFT_FLAGS) -module-name AllocatesOnHeap -c -o $(BUILD_DIR)/fixture/AllocatesOnHeap.o \
		$(ALLOCATION_FIXTURE) > $(BUILD_DIR)/fixture/build.log 2>&1; then \
		echo "ALLOCATION FIXTURE: compiled, but the kernel's flags must reject it"; exit 1; \
	fi
	@if ! grep -q "$(ALLOCATION_ERROR)" $(BUILD_DIR)/fixture/build.log; then \
		cat $(BUILD_DIR)/fixture/build.log; \
		echo "ALLOCATION FIXTURE: failed to compile, but not with \"$(ALLOCATION_ERROR)\""; exit 1; \
	fi
	@grep "$(ALLOCATION_ERROR)" $(BUILD_DIR)/fixture/build.log
	@echo "ALLOCATION FIXTURE: rejected as expected"

# test-boot: boots the normal kernel, expects the pass marker, then checks the exception log.
test-boot: $(KERNEL)
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(KERNEL) $(BUILD_DIR)/boot-test/pass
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

# test-build-system: checks the build's own rules in a scratch copy of the tree: rebuilds after a
# deleted source or a changed flag, nothing to do when nothing changed, and `clean`'s refusals.
# Not part of `test`: it builds the kernel several times.
test-build-system:
	sh $(BUILD_SYSTEM_TEST)

# MARK: - Build steps

# A list with no file yet counts as changed, so the steps that depend on it build.
$(INPUT_LISTS):

# The Swift steps below end with `touch`. swiftc leaves an output file as it is when the new one
# would be identical, and an output older than its prerequisites makes its step run again on every
# later build.

# The Support module: pure logic, compiled with no other kernel module on its search path.
$(SUPPORT_MODULE): $(SUPPORT_SOURCES) $(SUPPORT_INPUT_LIST) Makefile
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(SUPPORT_SEARCH_PATHS) -module-name Support \
		-emit-module -emit-module-path $@ $(SUPPORT_SOURCES)
	@touch $@

# The Arch module: the CPU layer, calling its assembly through the ArchAssembly Clang module.
$(ARCH_MODULE): $(ARCH_SOURCES) $(ARCH_HEADERS) $(ARCH_INPUT_LIST) $(SUPPORT_MODULE) Makefile
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(ARCH_SEARCH_PATHS) -module-name Arch \
		-emit-module -emit-module-path $@ $(ARCH_SOURCES)
	@touch $@

# The Drivers module: device drivers and the fenced MMIO access.
$(DRIVERS_MODULE): $(DRIVERS_SOURCES) $(DRIVERS_INPUT_LIST) $(SUPPORT_MODULE) Makefile
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(DRIVERS_SEARCH_PATHS) -module-name Drivers \
		-emit-module -emit-module-path $@ $(DRIVERS_SOURCES)
	@touch $@

# The Core module, compiled to the kernel's one Swift object: Embedded Swift generates the code of
# every module it imports, and of the standard library, in this step.
$(CORE_OBJECT): $(CORE_SOURCES) $(LIBRARY_MODULES) $(CORE_INPUT_LIST) Makefile
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) -module-name Core -c -o $@ $(CORE_SOURCES)
	@touch $@

# One object per assembly file, in a tree that mirrors the sources.
$(BUILD_DIR)/objects/%.o: %.S $(ASSEMBLY_INPUT_LIST) Makefile
	@mkdir -p $(dir $@)
	$(CLANG) $(ASSEMBLY_FLAGS) -c -o $@ $<

# The kernel image.
$(KERNEL): $(ASSEMBLY_OBJECTS) $(CORE_OBJECT) $(LINKER_SCRIPT) $(KERNEL_INPUT_LIST)
	$(LINKER) $(LINKER_FLAGS) -o $@ $(ASSEMBLY_OBJECTS) $(CORE_OBJECT)
