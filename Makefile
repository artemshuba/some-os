# Builds the someOS kernel, boots it in QEMU, and runs its tests and lint.
#
# The kernel is five Swift modules compiled with Embedded Swift for bare-metal aarch64: Support,
# Platform, Arch and Drivers are compiled to module files only, and Core, compiled last, generates
# the code of all five into one object. The assembly files are assembled beside it, and ld.lld
# links the lot with Kernel/Arch/aarch64/Boot/kernel.ld, which includes the platform's
# memory-map.ld, into build/kernel.elf, which QEMU's `virt` machine loads directly. Every tool is
# addressed by its full path; nothing relies on PATH except QEMU.
#
# This file is the only entry point: every public target and its `make help` comment are here. The
# rules of one part of the build live in mk/, each file included once, by path, where the variables
# it reads are defined; its header says what it holds and where it is read:
# - mk/programs.mk, in "Sources and output": the embedded programs and the bundle.
# - mk/installed.mk, in "Sources and output": the programs of a data disk.
# - mk/modules.mk, in "Sources and output": the libraries, the protocols and the typed domains.
# - mk/boot-lines.mk, in "Tests": the lines the boot tests require and the panics they accept.

# MARK: - Location

# The directory this Makefile is in, as an absolute path. Read before anything else is included,
# while the last name in MAKEFILE_LIST is this file's. `clean` deletes paths below it, so a make
# started elsewhere with `-f` still cleans this tree and nothing beside it.
override MAKEFILE_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

# The display name is independent of the Swift module and package identifiers.
SYSTEM_NAME := $(shell sh "$(MAKEFILE_DIR)/Tools/system-name.sh")
ifeq ($(SYSTEM_NAME),)
$(error Cannot read the system name)
endif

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
# The host's unit tests, optimized as modules: see Package.swift.
HOST_TESTS_FLAGS := -c release -Xswiftc -enable-testing
HOST_TESTS := $(SWIFT) test $(HOST_TESTS_FLAGS)
SWIFT_FORMAT := $(TOOLCHAIN_BIN)/swift-format
CLANG := $(TOOLCHAIN_BIN)/clang
LINKER := $(TOOLCHAIN_BIN)/ld.lld

# The symbol lister, which the boot test uses to find the zeroed data's probe words in the image.
LLVM_NM := $(TOOLCHAIN_BIN)/llvm-nm
LLVM_SYMBOLIZER := $(TOOLCHAIN_BIN)/llvm-symbolizer

# The object copier, which strips the programs the kernel carries.
LLVM_OBJCOPY := $(TOOLCHAIN_BIN)/llvm-objcopy

# The disassembler, which test-boot-stub-exclusives and test-exception-paths read the kernel's
# instructions with.
LLVM_OBJDUMP := $(TOOLCHAIN_BIN)/llvm-objdump

# The demangler, which turns the Swift symbols of a failed test-exception-paths into names.
SWIFT_DEMANGLE := $(TOOLCHAIN_BIN)/swift-demangle

# The emulator. Found on PATH; override with a full path to use another build.
QEMU ?= qemu-system-aarch64

# CMake, which runs picolibc's own build (Tools/build-picolibc.sh); found on PATH.
CMAKE ?= cmake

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
# - `-accel tcg`: the same emulated machine on any host. `thread=single` runs every core on one host
#   thread, one after another, so the lines QEMU logs for one exception are never interleaved with
#   another core's (QEMU 11.1.4 docs/devel/multi-thread-tcg.rst); check-exception-log.sh relies on
#   it.
# - `-smp 2`: two cores, the boot core and one the kernel starts, so every boot test runs with a
#   second core ticking beside the first.
# - `virt` defaults to secure=off and virtualization=off, so the CPU has no EL3 or EL2 and the
#   kernel starts at EL1 (QEMU 11.1.4 docs/system/arm/virt.rst, "Machine-specific options").
# - `-global virtio-mmio.force-legacy=false`: `virt`'s 32 virtio MMIO slots speak the legacy
#   transport, version 1, unless told otherwise (QEMU 11.1.4, `info qtree` shows
#   `force-legacy = true`); the kernel drives only the modern one, version 2 (virtio 1.3, 4.2.2).
# - `-device virtio-rng-device`: the entropy device the entropy domain drives, fed by QEMU's own
#   generator (`rng-builtin`, as `info qom-tree` shows), so it needs nothing from the host. It
#   lands in the last slot, `virtio_mmio@a003e00`; the kernel finds it by reading the slots.
#   `max-bytes=4096,period=10` lets it fill one 4 KiB page every 10 ms: unslowed, it fills a page
#   before the domain asks for it back (measured: no wait in three fills), so the domain's wait
#   for its interrupt would go untested.
# - `-device virtio-blk-device` over `-blockdev driver=null-co`: a 4 MiB disk with no file behind it,
#   which reads zeros and forgets writes, so a boot needs no image and two boots never share one.
#   It lands in the next slot down, `virtio_mmio@a003c00`.
# - `-device virtio-gpu-device,xres=640,yres=480`: the GPU, its one display 640x480, in the slot
#   below, `virtio_mmio@a003a00` (QEMU 11.1.4, `info qtree`). The order of the three flags sets the
#   slots; the kernel finds each device whatever its slot.
QEMU_MACHINE_FLAGS := -machine virt,gic-version=2 -accel tcg,thread=single -cpu cortex-a72 -smp 2 -m 128M -display none -monitor none -global virtio-mmio.force-legacy=false -device virtio-rng-device,max-bytes=4096,period=10 -blockdev driver=null-co,node-name=disk,size=4194304,read-zeroes=on -device virtio-blk-device,drive=disk -device virtio-gpu-device,xres=640,yres=480

# The block device's disk in QEMU_MACHINE_FLAGS, and a disk over an image file instead: `make run`
# and test-boot give it a fresh image (Tools/disk-image.py), which the scribe domain reads and writes
# and test-boot checks after the boot. A `-blockdev` of the `file` driver is a raw image.
NULL_DISK := driver=null-co,node-name=disk,size=4194304,read-zeroes=on
DISK_IMAGE_TOOL := Tools/disk-image.py

# The host's reader of the store on an image, and what requires a boot's clients to have left in it what
# they say; where the library's tests write stores, and what checks them there.
STORE_READER := Tools/read-store.py
STORE_CHECK := Tests/Boot/check-store.py
STORE_IMAGES = $(BUILD_DIR)/store-images
STORE_IMAGES_CHECK := Tests/LibraryTests/check-store-images.sh

# What requires a data disk to hold the programs that were installed on it, and where its test makes one.
PROGRAM_DISK_CHECK := Tests/ToolTests/check-program-disk.py
PROGRAM_DISK_TEST_DIR = $(BUILD_DIR)/program-disk

# The check of the programs a linked kernel carries against its profile's, apart from the inventory.
BUNDLE_CHECK := Tests/Programs/check-bundle.py

# The composition, flags and domain search paths recorded when Core was built.
CORE_INPUTS_CHECK := Tests/Build/check-core-inputs.py

RUN_DISK_IMAGE = $(BUILD_DIR)/disk.img

# The size of the disk `make run-fresh` makes, and `make run` when there is none, as 64G or 1T: the image
# is a sparse file, as large on the host as what was written to it. Empty for the tool's own, 1G, and for
# whatever the disk that is there has.
DISK_SIZE :=

# The size of the tests' disks, which QEMU_MACHINE_FLAGS' null disk has too, of the one that is as large as
# a real disk, of the one that has room for all the hoarder keeps and not for all it writes, of the one that the
# churner fills, and of the one that holds the streamer's newest two films and little more.
TEST_DISK_SIZE := 4M
LARGE_DISK_SIZE := 1T
STORAGE_LIMITS_DISK_SIZE := 52M
STORAGE_SPACE_DISK_SIZE := 4M
LARGE_VALUES_DISK_SIZE := 40M
with-disk-image = $(subst $(NULL_DISK),driver=file$(comma)node-name=disk$(comma)filename=$(2),$(1))

# with-screen-800x600: the machine flags $(1) with a GPU whose screen is 800x600, which the display
# refuses.
with-screen-800x600 = $(subst xres=640$(comma)yres=480,xres=800$(comma)yres=600,$(1))

# with-window: the machine flags $(1) with the GPU's screen in a window of QEMU's macOS display,
# `cocoa`, instead of nowhere. On a Retina display QEMU opens the window at half the screen's size
# and draws a quarter of the screen in it at twice its size; `zoom-to-fit=on` scales the whole
# screen to the window once the window is resized (docs/TRAPS.md).
with-window = $(subst -display none,-display cocoa$(comma)zoom-to-fit=on,$(1))

# The number of cores of QEMU_MACHINE_FLAGS, its `-smp`, which check-exception-log.sh is told.
QEMU_CORES := $(patsubst -smp%,%,$(filter -smp%,$(subst -smp ,-smp,$(QEMU_MACHINE_FLAGS))))

# The port QEMU's debugger stub listens on, on localhost only, for `make debug`.
GDB_PORT ?= 1234

# The host's loopback port that publishes the web site in the running guest.
PUBLISHER_PORT ?= 8081

# The data disk of run-site, and the first byte of the store in the image it comes from, counted from 1: the store
# library's images begin with a mebibyte that belongs to somebody else.
SITE_DISK := build/site-disk.img
SITE_STORE_START := 1048577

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
SOMEOS_SOURCES := $(shell find Kernel/someOS -name '*.swift' 2>/dev/null | sort)
# System policy shares Core's package and import rules. Select it independently of the
# bundled programs. The hosted check builds both source sets against the same machine stub.
EFI_KERNEL_BUILD := $(filter -DEFI_KERNEL,$(VARIANT_DEFINES))
CORE_FOLDERS := Kernel/Core System Tests/Guest/Boot Tests/UEFI
COMMON_CORE_SOURCES := $(shell find Kernel/Core -name '*.swift' 2>/dev/null | sort) \
	System/Startup/DisplayLives.swift System/Sessions/LaunchDecision.swift \
	System/Sessions/ShellProgram.swift System/Sessions/ShellResult+DomainEnd.swift \
	System/Sessions/ShellRights.swift System/Storage/InspectionRight.swift System/Storage/StorageDomains.swift \
	System/Storage/StorageLives.swift System/Storage/StoreRight.swift System/Storage/SupervisedStoreRight.swift \
	$(sort $(wildcard System/Network/*.swift))
EXCEPTION_MIGRATION_SOURCE := Tests/Guest/Boot/ExceptionMigration.swift
DIRECT_CORE_SOURCES := $(COMMON_CORE_SOURCES) System/Profiles/Direct.swift \
	$(filter-out $(EXCEPTION_MIGRATION_SOURCE), \
		$(shell find Tests/Guest/Boot -name '*.swift' 2>/dev/null | sort))
EFI_PROFILE := $(if $(filter -DSESSION_TEST,$(VARIANT_DEFINES)),Tests/UEFI/HeldStacks.swift Tests/UEFI/Session.swift Tests/UEFI/ShellChecks.swift Tests/UEFI/ShellProgram+Session.swift,System/Profiles/Interactive.swift System/Startup/DataDisk.swift)
EFI_CORE_SOURCES := $(COMMON_CORE_SOURCES) $(EFI_PROFILE) \
	System/Startup/GraphicalOutput.swift \
	System/Sessions/BootSession.swift System/Sessions/ForegroundProgram.swift \
	System/Sessions/KeyboardInput.swift System/Sessions/ProgramGroup.swift System/Sessions/ShellAdmission.swift \
	System/Sessions/ShellEndpoint.swift System/Sessions/ShellHost.swift System/Sessions/ShellHost+DataDisk.swift \
	System/Sessions/InstalledLaunch.swift System/Sessions/LaunchImage.swift System/Sessions/PendingRequest.swift \
	System/Sessions/PreparedStage.swift System/Sessions/ProgramRefusal+Reason.swift \
	$(sort $(wildcard System/Programs/*.swift))
CORE_SOURCES := $(if $(EFI_KERNEL_BUILD),$(EFI_CORE_SOURCES),$(DIRECT_CORE_SOURCES))
ASSEMBLY_SOURCES := $(shell find Kernel/Arch/aarch64 -name '*.S' 2>/dev/null | sort)
ARCH_HEADERS := $(ARCH_INCLUDE_DIR)/ArchAssembly.h $(ARCH_INCLUDE_DIR)/BoxFrame.h $(ARCH_INCLUDE_DIR)/BundleTable.h \
	$(ARCH_INCLUDE_DIR)/module.modulemap
ASSEMBLY_HEADERS := $(ARCH_INCLUDE_DIR)/CPUState.h $(ARCH_INCLUDE_DIR)/BoxFrame.h $(ARCH_INCLUDE_DIR)/BundleTable.h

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
SOMEOS_MODULE_DIR := $(BUILD_DIR)/modules/someOS
SOMEOS_MODULE := $(SOMEOS_MODULE_DIR)/someOS.swiftmodule
CORE_OBJECT := $(BUILD_DIR)/objects/Core.o
ASSEMBLY_OBJECTS := $(patsubst %.S,$(BUILD_DIR)/objects/%.o,$(ASSEMBLY_SOURCES))

# The embedded programs, their sources and their rules: mk/programs.mk. Read here, before the flags
# below expand PROGRAM_DIR.
include $(MAKEFILE_DIR)/mk/programs.mk

# The programs installed on a data disk instead, and the disk they are installed on: mk/installed.mk.
include $(MAKEFILE_DIR)/mk/installed.mk

# The Drivers module is compiled only when it has sources; swiftc refuses an empty module.
LIBRARY_MODULES := $(SUPPORT_MODULE) $(PLATFORM_MODULE) $(ARCH_MODULE) $(if $(DRIVERS_SOURCES),$(DRIVERS_MODULE)) \
	$(SOMEOS_MODULE)

# The libraries, the protocols and the typed domains, each registered once with its folder:
# mk/modules.mk. Read here, before the search paths below name their module directories.
include $(MAKEFILE_DIR)/mk/modules.mk

# The package Core and someOS share: what someOS declares `package`, such as a capability's
# initializer, Core may use and a domain, built without it, may not.
KERNEL_PACKAGE_FLAGS := -package-name someOSKernel

# Every step checks its command and input contents, including the records of dependencies.
# Make still orders the steps. Do not rely on its timestamp comparison, even for the final link.
# MFLAGS omits variable assignments. Short options can follow a long option on make 3.81.
SHORT_FLAGS = $(filter-out --%,$(MFLAGS))
BUILD_STEP = bash Tools/build-step.sh "$@" $(if $(findstring B,$(SHORT_FLAGS)),force,auto) $(filter-out FORCE,$^) --

# A comma for function arguments that must contain one.
comma := ,

# probe-address: the address of the symbol $(2) in the image $(1), as "0x" and 16 hexadecimal
# digits, read with llvm-nm when the recipe that uses it runs; empty when there is no such symbol.
probe-address = $(shell $(LLVM_NM) $(1) 2>/dev/null | awk '$$3 == "$(2)" { print "0x" $$1 }')

# poison-probe: the boot test's options that have QEMU's loader device fill the 8-byte word at the
# symbol $(2) of the image $(1) with ones before the CPU starts. Stops make when the image has no
# such symbol.
poison-probe = $(if $(call probe-address,$(1),$(2)),--qemu-arg -device --qemu-arg \
	loader$(comma)addr=$(call probe-address,$(1),$(2))$(comma)data=$(PROBE_POISON)$(comma)data-len=$(PROBE_POISON_BYTES), \
	$(error no symbol $(2) in $(1)))

# fault-test: the recipe of a fault test. Builds the self-test kernel $(1) (selftest-kernel-$(1)),
# boots it expecting a panic, requires QEMU's log to show one exception named $(2) and then the
# power-off, and has check-fault.sh compare the panic line with that exception and the image.
define fault-test
@$(MAKE) --no-print-directory selftest-kernel-$(1)
sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
	$(BUILD_DIR)/selftest-$(1)/kernel.elf $(BUILD_DIR)/boot-test/$(1)
sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(2)' $(BUILD_DIR)/boot-test/$(1)/qemu.log
sh Tests/Boot/check-fault.sh $(1) $(BUILD_DIR)/boot-test/$(1) $(BUILD_DIR)/selftest-$(1)/kernel.elf \
	"$(LLVM_NM)" "$(LLVM_SYMBOLIZER)"
endef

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
	$(if $(findstring ',$(MAKEFILE_DIR)),,yes), \
	$(shell cd '$(MAKEFILE_DIR)' && path='$(BUILD_DIR)' && \
		while [ "$$path" != build ]; do [ ! -L "$$path" ] && [ "$$path" != "$${path%/*}" ] || exit 1; \
			path=$${path%/*}; done && \
		[ ! -L build ] && echo yes))
override CLEANABLE_BUILD_DIR = $(if $(BUILD_DIR_IS_CLEANABLE),$(MAKEFILE_DIR)/$(BUILD_DIR),$(error \
	refusing to clean BUILD_DIR='$(BUILD_DIR)': expected build or a path below build without symlinks))

# MARK: - Concurrency runtime

# Swift's embedded concurrency runtime for the kernel's target, which the toolchain does not ship:
# `Tools/build-concurrency.sh` builds it from the Swift 6.4.3 source archive into CONCURRENCY_DIR,
# once for every kernel variant. Core imports its module and the kernel links its archive. The
# archive is downloaded by hand, once, from SWIFT_SOURCE_URL (37 MB), into artifacts/downloads/,
# which `make clean` leaves alone; the script checks its SHA-256 and unpacks what it reads into
# SWIFT_SOURCE_DIR.
SWIFT_SOURCE_ARCHIVE := artifacts/downloads/swift-6.4.3-RELEASE.tar.gz
SWIFT_SOURCE_URL := https://codeload.github.com/swiftlang/swift/tar.gz/refs/tags/swift-6.4.3-RELEASE
SWIFT_SOURCE_DIR := build/swift-source
CONCURRENCY_SCRIPT := Tools/build-concurrency.sh
CONCURRENCY_DIR := build/concurrency
CONCURRENCY_LIBRARY := $(CONCURRENCY_DIR)/libswift_Concurrency.a
CONCURRENCY_MODULE_DIR := $(CONCURRENCY_DIR)/module
CONCURRENCY_MODULE := $(CONCURRENCY_MODULE_DIR)/_Concurrency.swiftmodule/$(TARGET).swiftmodule

# How picolibc's step runs: forced by `make -B`, and when a header the same step installed beside
# the library is missing or changed, which its digests show.
PICOLIBC_STEP_MODE = $(if $(or $(findstring B,$(SHORT_FLAGS)),$(shell cd $(PICOLIBC_INCLUDE_DIR) 2>/dev/null \
	&& /usr/bin/shasum -a 256 --status -c $(CURDIR)/$(PICOLIBC_HEADER_DIGESTS) 2>/dev/null || echo changed)),force,auto)

# How the runtime's step runs: forced by `make -B`, and when the module, which the same step
# writes beside the library, is missing.
CONCURRENCY_STEP_MODE = $(if $(or $(findstring B,$(SHORT_FLAGS)),$(if $(wildcard $(CONCURRENCY_MODULE)),,missing)),force,auto)

# The macOS SDK, whose libc++ and C headers the runtime's C++ half compiles against, as the
# toolchain's own build does for a non-Darwin target on a macOS host.
MACOS_SDK = $(shell xcrun --show-sdk-path)

# MARK: - Flags

# Compile-time conditions for Core's self-test variants, such as -DSELFTEST_PANIC. Empty for the
# normal kernel; the test targets set it for the kernels they build.
SELFTEST_DEFINES ?=

ifneq ($(filter -DSELFTEST_EXCEPTION_MIGRATION,$(SELFTEST_DEFINES)),)
CORE_SOURCES += $(EXCEPTION_MIGRATION_SOURCE)
endif

# Compile-time conditions for a kernel built for one way of watching it, such as
# -DDISPLAY_WATCHED for `make run-display`. Empty for the normal kernel.
VARIANT_DEFINES ?=

# The condition every fault test's kernel is built with beside the one that picks its fault: it
# compiles `Machine.faultOnPurpose` and `DeliberateFault` in Kernel/Arch/aarch64/Machine.
DELIBERATE_FAULT_DEFINE := -DSELFTEST_DELIBERATE_FAULT

# The Swift flags every kernel module is compiled with, the same for all five. Search paths are
# not among them: each module gets its own, below.
# - Embedded Swift and the Volatile module for MMIO (Embedded Swift documentation, "Learning the
#   basics of Embedded Swift" and "Using Embedded Swift in baremetal mode").
# - Whole-module optimization, Swift 6 mode, size optimization with debug information.
# - Strict memory safety as an error: every unsafe operation must be marked `unsafe`.
# - No stack protector: the kernel provides no __stack_chk_guard or __stack_chk_fail.
# - One section per function, so the linker drops what nothing calls.
# - -ffreestanding: no C library behind the imported headers.
SWIFT_FLAGS := \
	-target $(TARGET) \
	-enable-experimental-feature Embedded \
	-enable-experimental-feature Volatile \
	-wmo -parse-as-library -swift-version 6 -Osize -g \
	-strict-memory-safety -Werror StrictMemorySafety \
	-Xfrontend -disable-stack-protector \
	-Xfrontend -function-sections \
	-Xcc -ffreestanding \
	$(SELFTEST_DEFINES) $(VARIANT_DEFINES)

# Where each module finds the modules it imports: only its own dependencies, so an import across
# the layering fails to build instead of relying on lint. `Synchronization` comes with the
# toolchain and is visible to every module.
# - Support imports nothing from the kernel.
# - Platform sees Support.
# - Arch sees Support, Platform and its own assembly's Clang module, ArchAssembly.
# - Drivers sees Support and Platform. `_Volatile` comes with the toolchain.
# - someOS, what typed domains import, sees only `_Concurrency`.
# - Core sees Support, Arch, Drivers, someOS and the domains its kernel builds. It also needs the directories of
#   Platform and of ArchAssembly: Embedded Swift compiles the code of Arch and Drivers inside Core's
#   build, and that code uses both. Lint keeps Core from importing either itself. Core, someOS and
#   the domains see `_Concurrency`, which the build makes (see the concurrency runtime below).
# - A library sees only `_Concurrency`.
# - A protocol sees someOS, the libraries and `_Concurrency`.
# - A domain sees someOS, the protocols, the libraries and `_Concurrency`, and nothing of the
#   kernel's.
SUPPORT_SEARCH_PATHS :=
PLATFORM_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR)
ARCH_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(PLATFORM_MODULE_DIR) -I $(ARCH_INCLUDE_DIR)
DRIVERS_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(PLATFORM_MODULE_DIR)
SOMEOS_SEARCH_PATHS := -I $(CONCURRENCY_MODULE_DIR)
CORE_KERNEL_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(PLATFORM_MODULE_DIR) -I $(ARCH_MODULE_DIR) \
	-I $(ARCH_INCLUDE_DIR) $(if $(DRIVERS_SOURCES),-I $(DRIVERS_MODULE_DIR)) -I $(CONCURRENCY_MODULE_DIR) \
	-I $(SOMEOS_MODULE_DIR) -I $(SWIFT_LIBRARY_MODULE_DIR) -I $(PROTOCOL_MODULE_DIR)
CORE_SEARCH_PATHS := $(CORE_KERNEL_SEARCH_PATHS) $(KERNEL_DOMAIN_SEARCH_PATHS)
# What the EFI kernels' Core sees, whatever kernel this build makes: test-fixture checks with it.
PRODUCT_CORE_SEARCH_PATHS := $(CORE_KERNEL_SEARCH_PATHS) $(PRODUCT_DOMAIN_SEARCH_PATHS)
SWIFT_LIBRARY_SEARCH_PATHS := -I $(CONCURRENCY_MODULE_DIR)
PROTOCOL_SEARCH_PATHS := -I $(SOMEOS_MODULE_DIR) -I $(SWIFT_LIBRARY_MODULE_DIR) -I $(CONCURRENCY_MODULE_DIR)
DOMAIN_SEARCH_PATHS := -I $(SOMEOS_MODULE_DIR) -I $(SWIFT_LIBRARY_MODULE_DIR) -I $(PROTOCOL_MODULE_DIR) \
	-I $(CONCURRENCY_MODULE_DIR)

# The assembler's flags: the same target, with debug line information for the debugger, the
# directory of CPUState.h, BoxFrame.h and BundleTable.h, the constants the assembly files share, and
# the directory of the programs' images, which the bundle includes.
ASSEMBLY_FLAGS := $(filter -DEFI_KERNEL,$(VARIANT_DEFINES)) -target $(TARGET) -g -I $(ARCH_INCLUDE_DIR) -I $(PROGRAM_DIR)

# The linker's flags: a static image with no C library, unused sections dropped, laid out by the
# linker script. `-L` is where the script's `INCLUDE memory-map.ld` finds the platform's part. No
# option tolerates an undefined symbol.
LINKER_FLAGS := -static -nostdlib --gc-sections -L $(PLATFORM_DIR) -T $(LINKER_SCRIPT) -Map=$(BUILD_DIR)/kernel.map

# MARK: - Tests

# Seconds a boot that should pass or panic may take before it counts as a hang. It takes from
# five to nine, and more under concurrent builds. A boot that ends does not wait for the rest.
BOOT_TIMEOUT_SECONDS := 30

# How many seconds the sweeps of stops may take: they run their domains some thousands of times.
STOPS_TIMEOUT_SECONDS := 90

# Seconds the deliberately hanging kernel runs before the timeout ends it.
HANG_TIMEOUT_SECONDS := 3

BOOT_TEST := Tests/Boot/boot-test.sh
# The exception-log check, told how many cores the machine has.
EXCEPTION_LOG_CHECK := Tests/Boot/check-exception-log.sh --cores $(QEMU_CORES)
HARNESS_SELF_TEST := Tests/Boot/harness-self-test.sh
BUILD_SYSTEM_TEST := Tests/Build/build-system-test.sh
BREAKAGES_TEST := Tests/Build/breakages-test.py
EXCEPTION_PATHS_CHECK := Tests/Build/exception-paths.sh
HOSTED_SEAM_CHECK := Tests/Build/hosted-seam.sh
SOURCE_CHECKS := Tests/Lint/source-checks.sh
BOOT_STRINGS_CHECK := Tests/Lint/boot-strings.sh
MAKE_HELP := Tools/make-help.sh

# Sources that must not compile with the kernel's flags against the kernel's modules. Each starts
# with a line `// expect-error: <text>`, and test-fixture requires the compiler to fail with <text>.
REJECTED_SOURCES_DIR := Tests/Build/Rejected
REJECTED_SOURCES := $(sort $(wildcard $(REJECTED_SOURCES_DIR)/*.swift $(REJECTED_SOURCES_DIR)/Drivers/*.swift \
	$(REJECTED_SOURCES_DIR)/Core/*.swift $(REJECTED_SOURCES_DIR)/Domain/*.swift \
	$(REJECTED_SOURCES_DIR)/Product/*.swift))

# Sources a typed domain may hold, which must build as a domain does: the domain rules must not refuse
# what a domain needs.
ACCEPTED_DOMAIN_SOURCES := $(sort $(wildcard Tests/Build/Accepted/Domain/*.swift))

# Sources the EFI kernels' Core may hold, which must build against the modules those kernels see: the
# rejected product sources fail for the guest domain they import, not for the search paths.
ACCEPTED_PRODUCT_SOURCES := $(sort $(wildcard Tests/Build/Accepted/Product/*.swift))

# The start of a rejected source's first line, before the error it must fail with.
EXPECTED_ERROR_PREFIX := // expect-error:

# The lines each boot test requires and the panics each self-test kernel gives: mk/boot-lines.mk.
include $(MAKEFILE_DIR)/mk/boot-lines.mk

# The boot test starts QEMU with the same binary and machine as `make run`.
export QEMU QEMU_MACHINE_FLAGS

# MARK: - Main targets

.DEFAULT_GOAL := build
.PHONY: desktop-kernel run-desktop test-desktop
.PHONY: run-graphics test-graphics graphics-kernel run-layers test-layers run-pointer test-pointer run-layer-viewer layer-reference
.PHONY: build run run-fresh run-display test test-quick test-kernels $(SELFTEST_KERNEL_TARGETS) debug lint help tools clean check-tools FORCE
.PHONY: test-harness test-host test-fixture test-boot test-boot-smp4 test-display test-boot-max test-panic test-hang test-trap test-fault
.PHONY: test-display-refused test-disk-departures test-short-replies test-store test-large-disk \
	test-unfit-disks test-storage-faults test-storage-limits test-storage-space test-storage-boots
.PHONY: test-storage-pieces test-large-values test-storage-recovery test-storage-trace test-storage-replay
.PHONY: test-fault-null test-fault-write test-fault-execute test-fault-overflow test-thread-overflow
.PHONY: test-core-fault
.PHONY: test-domain-kernel-trap
.PHONY: test-net test-tcp test-task-switch test-stack-starvation test-console-writers test-swift-apps test-domain-stops
.PHONY: test-memory test-heap-retention test-site-format
.PHONY: test-second-owner test-other-controller test-boot-stub-exclusives
.PHONY: test-early-allocation test-interrupt-allocation test-exception-migration test-exception-paths test-hosted-seam
.PHONY: test-build-system test-breakages test-program-disk build-host-tests concurrency picolibc

# build: builds the kernel ELF, $(BUILD_DIR)/kernel.elf.
build: $(KERNEL)

# Keep the firmware build independent of the direct kernel graph.
.PHONY: image run-uefi run-keyboard test-keyboard test-uefi test-uefi-direct efi-kernel test-uefi-kernel test-uefi-memory
.PHONY: test-efi-inputs

# efi-kernel: build the real kernel that requires the firmware memory map.
efi-kernel:
	@$(MAKE) --no-print-directory build BUILD_DIR=build/efi-kernel VARIANT_DEFINES=-DEFI_KERNEL PROGRAM_PROFILE=product

# image: writes a new build/uefi/someOS.img containing the loader and the persistent kernel.
image: efi-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# run-uefi boots the serial console and serves the site at http://127.0.0.1:8080/.
# Set SITE_PORT to change the host port or NETWORK=off to omit the network card.
# Ctrl+C goes to the guest. Type shutdown to exit.
# `DATA_DISK=<image>` attaches a raw image as a second disk, here and in run-keyboard. With a store on it the guest
# takes a new site from publish-site, on the host's port PUBLISHER_PORT.
run-uefi: efi-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# run-keyboard: boots the graphical terminal with a serial mirror. Override RESOLUTION=1280x720.
run-keyboard: efi-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

.PHONY: publish-site rollback-site site-state
# publish-site: sends the pages of Site/ to the running guest, which serves them from then on, also after a restart.
publish-site:
	@python3 -I Tools/publish-site.py --port $(PUBLISHER_PORT) publish

# rollback-site: has the running guest serve the site of the revision before, or of REVISION=<number>, again.
rollback-site:
	@python3 -I Tools/publish-site.py --port $(PUBLISHER_PORT) rollback $(REVISION)

# site-state: asks the running guest which revision of the site it is at.
site-state:
	@python3 -I Tools/publish-site.py --port $(PUBLISHER_PORT) state

.PHONY: session-kernel test-session
# session-kernel: isolate injected peers from both interactive images and direct boot.
session-kernel:
	@$(MAKE) --no-print-directory build BUILD_DIR=build/session VARIANT_DEFINES="-DEFI_KERNEL -DSESSION_TEST" \
		PROGRAM_PROFILE=swift-apps
	python3 -I $(BUNDLE_CHECK) swift-apps build/session
	python3 -I $(CORE_INPUTS_CHECK) session build/session

test-uefi-kernel: session-kernel site-kernel data-disk-store shared-disks

# test-session: repeated start, fallback and stop with real devices. A second boot has room for every thread
# stack, and launches a command with none free.
test-session: session-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

INSTALLED_TEST_DIR := build/installed-programs

.PHONY: installed-program-disks test-installed-programs
# installed-program-disks: installs `stamp` on three data disks, after the EFI kernel was built: a build of it on each
# of two, and on the third its first build under several names, with a defect in most.
installed-program-disks: efi-kernel | check-tools
	@rm -rf $(INSTALLED_TEST_DIR)
	@mkdir -p $(INSTALLED_TEST_DIR)
	set -e; for build in 2-two 1-one; do \
		$(MAKE) --no-print-directory program-disk PROGRAMS=stamp STAMP=$${build%-*} PROGRAM_DISK_SIZE=$(TEST_DISK_SIZE) \
			PROGRAM_DISK_IMAGE=$(INSTALLED_TEST_DIR)/$${build#*-}.img; \
		cp $(INSTALLED_DIR)/stamp.elf $(INSTALLED_TEST_DIR)/stamp-$${build%-*}.elf; \
	done
	cp $(INSTALLED_TEST_DIR)/one.img $(INSTALLED_TEST_DIR)/refused.img
	set -e; install() { name=$$1; shift; $(PROGRAM_DISK_TOOL) install $(INSTALLED_TEST_DIR)/refused.img $$name \
			$(INSTALLED_TEST_DIR)/stamp-1.elf --description '$(INSTALLED_DESCRIPTION_stamp)' "$$@"; }; \
		install version; install sink --reads-input; \
		install missing --defect missing-image; install short --defect short-image; \
		install wrong --reads-input --defect wrong-digest; install damaged --defect damaged-program; \
		install large --defect oversized-image

# test-installed-programs: runs programs from a data disk on a kernel that does not carry them, and refuses broken ones.
test-installed-programs: efi-kernel installed-program-disks
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

.PHONY: site-kernel test-site
# site-kernel: the product with the web server's test requests, which fault it and the network driver.
site-kernel:
	@$(MAKE) --no-print-directory build BUILD_DIR=build/site VARIANT_DEFINES="-DEFI_KERNEL -DSITE_TEST" \
		PROGRAM_PROFILE=product
	python3 -I $(CORE_INPUTS_CHECK) site build/site

# test-site: serves the built-in site to a host client over QEMU's user network, through faults of the web
# server and the network driver, and stops it with the guest.
test-site: site-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

.PHONY: site-store test-site-publication
# site-store: has the store library write two publications of the site to a disk image, and stores without one.
site-store: check-tools
	@rm -rf build/site-store
	python3 -I Tests/UEFI/site-publications.py build/site-store
	SOMEOS_STORE_IMAGES=$(abspath build/site-store) SOMEOS_SITE_PUBLICATIONS=$(abspath build/site-store) \
		$(HOST_TESTS) --filter 'SiteImageTests|StoreImageTests.anEmptyStore'

# test-site-publication: serves the site from the store of a data disk, through faults of the storage domain, the
# web server and the network driver and a restart, and refuses one that cannot be read.
test-site-publication: site-kernel site-store
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

.PHONY: test-site-publisher
# test-site-publisher: publishes sites to the running product and goes back to earlier ones, while clients read, and
# restarts it with the same disk.
test-site-publisher: efi-kernel site-store
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

.PHONY: test-site-faults
# test-site-faults: breaks the storage domain, the publisher and the network driver around publications, leaves slow
# clients to the site and cuts the power, on one disk.
test-site-faults: site-kernel site-store
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

SHARED_TEST_DIR := build/shared-disk

.PHONY: shared-disks test-shared-disk
# shared-disks: installs `stamp` beside the published site on one data disk, and beside an empty store on another.
shared-disks: installed-program-disks site-store
	@rm -rf $(SHARED_TEST_DIR)
	@mkdir -p $(SHARED_TEST_DIR)
	set -e; for name in site vacant; do \
		tail -c +$(SITE_STORE_START) build/site-store/$$name.img > $(SHARED_TEST_DIR)/$$name.img; \
		$(PROGRAM_DISK_TOOL) install $(SHARED_TEST_DIR)/$$name.img stamp $(INSTALLED_TEST_DIR)/stamp-1.elf \
			--description '$(INSTALLED_DESCRIPTION_stamp)'; \
	done

# test-shared-disk: serves the site and starts installed programs from one data disk, through faults of the storage
# domain, without a network and with a disk that stops answering.
test-shared-disk: efi-kernel site-kernel shared-disks
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

.PHONY: site-disk run-site
# site-disk: makes the data disk that keeps published sites, unless it is there. Removing it loses them.
site-disk:
	@[ -e "$(SITE_DISK)" ] || { $(MAKE) --no-print-directory site-store \
		&& tail -c +$(SITE_STORE_START) build/site-store/vacant.img > "$(SITE_DISK).new" \
		&& mv "$(SITE_DISK).new" "$(SITE_DISK)"; }

# run-site: installs PROGRAMS on that disk and boots the interactive system with it, so that the shell runs them and
# publish-site and rollback-site change the site. `PROGRAMS=` leaves the disk's programs as they are.
run-site: site-disk
	@$(MAKE) --no-print-directory program-disk PROGRAM_DISK_IMAGE="$(SITE_DISK)"
	@$(MAKE) --no-print-directory run-uefi DATA_DISK="$(abspath $(SITE_DISK))"

.PHONY: data-disk-store test-data-disk
# data-disk-store: has the store library write an empty store to a disk image.
data-disk-store: check-tools
	@rm -rf build/data-disk
	@mkdir -p build/data-disk
	SOMEOS_STORE_IMAGES=$(abspath build/data-disk) $(HOST_TESTS) --filter StoreImageTests.anEmptyStore

# test-data-disk: boots the interactive kernel with a second disk, before and after the boot disk.
test-data-disk: efi-kernel data-disk-store
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

.PHONY: test-terminal
# test-terminal: verifies rendered EFI console pixels, keyboard editing, scrolling and serial fallback.
test-terminal: efi-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# test-keyboard: checks VirtIO keyboard input, pointer detection and the serial fallback.
test-keyboard: efi-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# test-uefi-kernel: checks the real EFI kernel, its memory ownership and its console.
# test-uefi-memory: only the part that compares the kernel's page frames with the firmware's map.
test-uefi-kernel test-uefi-memory: test-efi-inputs
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# test-efi-inputs: builds both EFI kernels and checks what they were made of. Each must bundle its
# profile's programs and compile Core without the guest boot scenarios and the guest domains.
test-efi-inputs: efi-kernel
	@$(MAKE) --no-print-directory build BUILD_DIR=build/efi-test VARIANT_DEFINES="-DEFI_KERNEL -DEFI_TEST" \
		PROGRAM_PROFILE=efi-test
	python3 -I $(BUNDLE_CHECK) product build/efi-kernel
	python3 -I $(BUNDLE_CHECK) efi-test build/efi-test
	python3 -I $(CORE_INPUTS_CHECK) product build/efi-kernel
	python3 -I $(CORE_INPUTS_CHECK) efi-test build/efi-test

# test-uefi: checks the disk, Swift load plan and firmware handoff including refusals.
test-uefi:
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# test-uefi-direct: verifies that the firmware loader refuses the actual direct-boot kernel.
test-uefi-direct: $(KERNEL) | check-tools
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" DIRECT_KERNEL="$(KERNEL)" $@

# run: boots the kernel in QEMU with its serial port on this terminal, its disk the image the last run
# left in $(RUN_DISK_IMAGE). The first run makes it, of DISK_SIZE; `run-fresh` and `clean` start over.
# The store on it frees nothing, and grows by about 130 KiB a run.
run: $(KERNEL)
	python3 -I $(DISK_IMAGE_TOOL) keep $(RUN_DISK_IMAGE) $(DISK_SIZE)
	$(QEMU) $(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(RUN_DISK_IMAGE)) -serial stdio -kernel $(KERNEL)

# run-fresh: boots like `run`, with a new disk of DISK_SIZE, which later runs then keep.
run-fresh: $(KERNEL)
	python3 -I $(DISK_IMAGE_TOOL) make $(RUN_DISK_IMAGE) $(DISK_SIZE)
	@$(MAKE) --no-print-directory run

.PHONY: program-disk
# program-disk: installs PROGRAMS on the data disk image PROGRAM_DISK_IMAGE, in place of those of their names. Makes
# the image, of PROGRAM_DISK_SIZE, when there is none, and lists what is on it. Never for an image that a machine is
# running on.
program-disk: $(patsubst %,$(INSTALLED_DIR)/%.elf,$(filter $(INSTALLED_PROGRAMS),$(PROGRAMS))) | check-tools
	$(if $(UNKNOWN_INSTALLED_PROGRAMS),$(error mk/installed.mk has no program $(UNKNOWN_INSTALLED_PROGRAMS)))
	@test -e '$(PROGRAM_DISK_IMAGE)' || $(PROGRAM_DISK_TOOL) make '$(PROGRAM_DISK_IMAGE)' $(PROGRAM_DISK_SIZE)
	@set -e; $(foreach name,$(PROGRAMS),$(PROGRAM_DISK_TOOL) install '$(PROGRAM_DISK_IMAGE)' $(name) \
		$(INSTALLED_DIR)/$(name).elf --description '$(INSTALLED_DESCRIPTION_$(name))' $(INSTALLED_OPTIONS_$(name));)
	@$(PROGRAM_DISK_TOOL) list '$(PROGRAM_DISK_IMAGE)'

# The kernel `make run-display` boots: built with DISPLAY_WATCHED, so the display's frame stays on
# the screen long enough to look at.
RUN_DISPLAY_DIR = $(BUILD_DIR)/run-display

# run-display: boots like `run`, on the same disk, with QEMU's screen in a window and a kernel that
# keeps the display's Swift logo on it for thirty seconds instead of one, time to resize the window,
# which shows the whole screen only after that. The window closes when the kernel powers off.
run-display:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(RUN_DISPLAY_DIR) VARIANT_DEFINES=-DDISPLAY_WATCHED \
		PROGRAM_PROFILE=direct
	python3 -I $(DISK_IMAGE_TOOL) keep $(RUN_DISK_IMAGE) $(DISK_SIZE)
	$(QEMU) $(call with-disk-image,$(call with-window,$(QEMU_MACHINE_FLAGS)),$(RUN_DISK_IMAGE)) -serial stdio \
		-kernel $(RUN_DISPLAY_DIR)/kernel.elf

# MARK: - Self-test kernels

# The self-test kernels: each is built in $(BUILD_DIR)/selftest-<name> with its own compile-time
# conditions, below, and booted by its test, test-<name>.
SELFTEST_KERNELS := net tcp heap-retention panic hang trap fault fault-null fault-write fault-execute fault-overflow core-fault thread-overflow domain-kernel-trap stack-starvation console-writers swift-apps domain-stops task-switch second-owner early-allocation interrupt-allocation exception-migration disk-departures short-replies storage-faults storage-limits storage-space large-values storage-recovery storage-replay
SELFTEST_KERNEL_DEFINES_heap-retention := -DSELFTEST_HEAP_RETENTION
SELFTEST_KERNEL_DEFINES_net := -DSELFTEST_NET
SELFTEST_KERNEL_DEFINES_tcp := -DSELFTEST_TCP
SELFTEST_KERNEL_DEFINES_panic := -DSELFTEST_PANIC
SELFTEST_KERNEL_DEFINES_hang := -DSELFTEST_HANG
SELFTEST_KERNEL_DEFINES_trap := -DSELFTEST_TRAP
SELFTEST_KERNEL_DEFINES_fault := $(DELIBERATE_FAULT_DEFINE) -DSELFTEST_FAULT
SELFTEST_KERNEL_DEFINES_fault-null := $(DELIBERATE_FAULT_DEFINE) -DSELFTEST_FAULT_NULL
SELFTEST_KERNEL_DEFINES_fault-write := $(DELIBERATE_FAULT_DEFINE) -DSELFTEST_FAULT_WRITE
SELFTEST_KERNEL_DEFINES_fault-execute := $(DELIBERATE_FAULT_DEFINE) -DSELFTEST_FAULT_EXECUTE
SELFTEST_KERNEL_DEFINES_fault-overflow := $(DELIBERATE_FAULT_DEFINE) -DSELFTEST_FAULT_OVERFLOW
SELFTEST_KERNEL_DEFINES_core-fault := $(DELIBERATE_FAULT_DEFINE) -DSELFTEST_CORE_FAULT
SELFTEST_KERNEL_DEFINES_thread-overflow := -DSELFTEST_THREAD_OVERFLOW
SELFTEST_KERNEL_DEFINES_domain-kernel-trap := -DSELFTEST_DOMAIN_KERNEL_TRAP
SELFTEST_KERNEL_DEFINES_stack-starvation := -DSELFTEST_STACK_STARVATION
SELFTEST_KERNEL_DEFINES_console-writers := -DSELFTEST_CONSOLE_WRITERS
SELFTEST_KERNEL_DEFINES_swift-apps := -DSELFTEST_SWIFT_APPS
SELFTEST_KERNEL_DEFINES_domain-stops := -DSELFTEST_DOMAIN_STOPS
SELFTEST_KERNEL_DEFINES_task-switch := -DSELFTEST_TASK_SWITCH
SELFTEST_KERNEL_DEFINES_second-owner := -DSELFTEST_SECOND_OWNER
SELFTEST_KERNEL_DEFINES_early-allocation := -DSELFTEST_EARLY_ALLOCATION
SELFTEST_KERNEL_DEFINES_interrupt-allocation := -DSELFTEST_INTERRUPT_ALLOCATION
SELFTEST_KERNEL_DEFINES_exception-migration := -DSELFTEST_EXCEPTION_MIGRATION
SELFTEST_KERNEL_DEFINES_disk-departures := -DSELFTEST_DISK_DEPARTURES
SELFTEST_KERNEL_DEFINES_short-replies := -DSELFTEST_SHORT_REPLIES
SELFTEST_KERNEL_DEFINES_storage-faults := -DSELFTEST_STORAGE_FAULTS
SELFTEST_KERNEL_DEFINES_storage-limits := -DSELFTEST_STORAGE_LIMITS
SELFTEST_KERNEL_DEFINES_storage-space := -DSELFTEST_STORAGE_SPACE
SELFTEST_KERNEL_DEFINES_large-values := -DSELFTEST_LARGE_VALUES
SELFTEST_KERNEL_DEFINES_storage-recovery := -DSELFTEST_STORAGE_RECOVERY
SELFTEST_KERNEL_DEFINES_storage-replay := -DSELFTEST_STORAGE_REPLAY

# The programs each self-test kernel carries, by its profile (mk/programs.mk). empty: the kernels that stop
# before any program starts, or take a path of their own; swift-apps: the Swift applications' test, after
# the ordinary sequence; direct: the rest, which run the ordinary sequence, or the part of it a boot
# argument picks. Every self-test kernel is in exactly one list, or make stops.
SELFTEST_KERNELS_EMPTY := net tcp domain-stops heap-retention hang trap fault fault-null fault-write fault-execute fault-overflow \
	second-owner early-allocation interrupt-allocation
SELFTEST_KERNELS_SWIFT_APPS := swift-apps
SELFTEST_KERNELS_DIRECT := panic core-fault thread-overflow domain-kernel-trap stack-starvation console-writers \
	task-switch exception-migration disk-departures short-replies storage-faults storage-limits storage-space \
	large-values storage-recovery storage-replay
SELFTEST_KERNELS += wake-latency
SELFTEST_KERNELS_EMPTY += wake-latency
SELFTEST_KERNEL_DEFINES_wake-latency := -DSELFTEST_WAKE_LATENCY
SELFTEST_PROFILED_KERNELS := $(SELFTEST_KERNELS_EMPTY) $(SELFTEST_KERNELS_SWIFT_APPS) $(SELFTEST_KERNELS_DIRECT)

$(if $(filter-out $(SELFTEST_KERNELS),$(SELFTEST_PROFILED_KERNELS)),$(error self-test kernels with a program \
	profile but no entry in SELFTEST_KERNELS: $(filter-out $(SELFTEST_KERNELS),$(SELFTEST_PROFILED_KERNELS))))
$(if $(filter-out $(SELFTEST_PROFILED_KERNELS),$(SELFTEST_KERNELS)),$(error self-test kernels with no program \
	profile: $(filter-out $(SELFTEST_PROFILED_KERNELS),$(SELFTEST_KERNELS))))
$(if $(filter $(words $(SELFTEST_KERNELS)),$(words $(SELFTEST_PROFILED_KERNELS))),,$(error a self-test kernel \
	has more than one program profile))

# The program profile of self-test kernel $(1).
selftest-profile = $(if $(filter $(1),$(SELFTEST_KERNELS_EMPTY)),empty,$(if \
	$(filter $(1),$(SELFTEST_KERNELS_SWIFT_APPS)),swift-apps,direct))

# Default to eight concurrent self-test builds. Each build uses
# `-j1` because whole-module compilation of Core already occupies a core.
TEST_JOBS ?= 8

# The targets that build one self-test kernel each.
SELFTEST_KERNEL_TARGETS := $(addprefix selftest-kernel-,$(SELFTEST_KERNELS))

# selftest-kernel-<name>: builds the self-test kernel <name> in $(BUILD_DIR)/selftest-<name>.
$(SELFTEST_KERNEL_TARGETS): selftest-kernel-%:
	@$(MAKE) -j1 --no-print-directory build BUILD_DIR=$(BUILD_DIR)/selftest-$* \
		SELFTEST_DEFINES='$(SELFTEST_KERNEL_DEFINES_$*)' PROGRAM_PROFILE=$(call selftest-profile,$*)

# test-kernels: builds the normal kernel, then every self-test kernel, $(TEST_JOBS) at once, so that
# the boot tests after it find them built. The normal kernel goes first: it builds the concurrency
# runtime and picolibc, which every kernel shares, so the builds at once only check them, and even
# under `make -B` do not build them again, each over the others.
test-kernels:
	@$(MAKE) --no-print-directory build
	@$(MAKE) --no-print-directory -j$(TEST_JOBS) $(SELFTEST_KERNEL_TARGETS) \
		CONCURRENCY_STEP_MODE=auto PICOLIBC_STEP_MODE=auto

.PHONY: test-plan test-affected test-selection test-console-host

# test-plan: previews the checks for changes since the merge base with BASE (main by default).
test-plan:
	@python3 -I Tools/test-plan.py

# test-affected: selects and runs the development checks in test-plan.
test-affected:
	@python3 -I Tools/test-plan.py --run

# test-selection: checks path rules, Git discovery and execution without booting a guest.
test-selection:
	python3 -I Tests/Build/test-plan-test.py

# test-console-host: checks raster text, keyboard layout and command editing on the host.
test-console-host: check-tools
	$(HOST_TESTS) --filter 'RasterTextTests|KeyboardLayoutTests|ConsoleLineTests|CommandTests|ShellSessionTests|ShellLaunchTests|ShellCatalogEntryTests|CommandCatalogTests'

# test-quick: runs the host tests and store images, one full boot on a new disk and three focused
# disk boots on an image they share. `make test` has all of them.
test-quick:
	@$(MAKE) --no-print-directory test-host
	@$(MAKE) --no-print-directory test-store-images
	@$(MAKE) --no-print-directory test-boot
	@$(MAKE) --no-print-directory test-store

# test: runs the harness self-test, the host tests, the rejected sources, builds every kernel the
# boot tests need at once (test-kernels), then runs the boot tests and the check of the kernel's
# instructions one at a time, stopping at the first failure.
test:
	@$(MAKE) --no-print-directory test-harness
	@$(MAKE) --no-print-directory test-host
	@$(MAKE) --no-print-directory test-site-format
	@$(MAKE) --no-print-directory test-store-images
	@$(MAKE) --no-print-directory test-program-disk
	@$(MAKE) --no-print-directory test-hosted-seam
	@$(MAKE) --no-print-directory test-fixture
	@$(MAKE) --no-print-directory test-kernels
	@$(MAKE) --no-print-directory test-boot
	@$(MAKE) --no-print-directory test-boot-smp4
	@$(MAKE) --no-print-directory test-store
	@$(MAKE) --no-print-directory test-large-disk
	@$(MAKE) --no-print-directory test-unfit-disks
	@$(MAKE) --no-print-directory test-storage-faults
	@$(MAKE) --no-print-directory test-storage-limits
	@$(MAKE) --no-print-directory test-storage-space
	@$(MAKE) --no-print-directory test-storage-pieces
	@$(MAKE) --no-print-directory test-large-values
	@$(MAKE) --no-print-directory test-storage-recovery
	@$(MAKE) --no-print-directory test-storage-replay
	@$(MAKE) --no-print-directory test-display
	@$(MAKE) --no-print-directory test-graphics
	@$(MAKE) --no-print-directory test-layers
	@$(MAKE) --no-print-directory test-pointer
	@$(MAKE) --no-print-directory test-desktop
	@$(MAKE) --no-print-directory test-display-refused
	@$(MAKE) --no-print-directory test-disk-departures
	@$(MAKE) --no-print-directory test-net
	@$(MAKE) --no-print-directory test-tcp
	@$(MAKE) --no-print-directory test-short-replies
	@$(MAKE) --no-print-directory test-boot-max
	@$(MAKE) --no-print-directory test-panic
	@$(MAKE) --no-print-directory test-hang
	@$(MAKE) --no-print-directory test-trap
	@$(MAKE) --no-print-directory test-fault
	@$(MAKE) --no-print-directory test-fault-null
	@$(MAKE) --no-print-directory test-fault-write
	@$(MAKE) --no-print-directory test-fault-execute
	@$(MAKE) --no-print-directory test-fault-overflow
	@$(MAKE) --no-print-directory test-core-fault
	@$(MAKE) --no-print-directory test-thread-overflow
	@$(MAKE) --no-print-directory test-domain-kernel-trap
	@$(MAKE) --no-print-directory test-task-switch
	@$(MAKE) --no-print-directory test-wake-latency
	@$(MAKE) --no-print-directory test-stack-starvation
	@$(MAKE) --no-print-directory test-console-writers
	@$(MAKE) --no-print-directory test-swift-apps
	@$(MAKE) --no-print-directory test-domain-stops
	@$(MAKE) --no-print-directory test-memory
	@$(MAKE) --no-print-directory test-heap-retention
	@$(MAKE) --no-print-directory test-second-owner
	@$(MAKE) --no-print-directory test-other-controller
	@$(MAKE) --no-print-directory test-early-allocation
	@$(MAKE) --no-print-directory test-interrupt-allocation
	@$(MAKE) --no-print-directory test-exception-migration
	@$(MAKE) --no-print-directory test-boot-stub-exclusives
	@$(MAKE) --no-print-directory test-exception-paths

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

# lint: checks formatting with the toolchain's swift-format, then the source tree's rules, then that
# the boot's lines agree between the kernel and the tests.
lint: check-tools
	$(SWIFT_FORMAT) lint --strict --configuration .swift-format -r Kernel System Libraries Protocols Domains Tests Loader Commands Runtime/Swift \
		Tools/LayerViewer Tools/ProgramDisk Tools/DesktopWindow.swift Package.swift
	sh $(SOURCE_CHECKS) '$(DOMAINS)' '$(CORE_FOLDERS)'
	sh $(BOOT_STRINGS_CHECK)

# help: lists the targets with the first sentence of each one's comment. docs/TESTING.md says what
# each step of `test` proves.
help:
	@sh $(MAKE_HELP) $(firstword $(MAKEFILE_LIST))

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

# test-harness: checks test selection, boot outcomes with a fake QEMU, the disk trace
# validator, the product test's reader and the deliberate breakage tool without starting a guest.
test-harness: test-selection
	sh $(HARNESS_SELF_TEST) $(BUILD_DIR)/harness-self-test
	python3 -I $(BREAKAGES_TEST)
	python3 -I Tests/Boot/unfit-disk-test.py
	python3 -I Tests/UEFI/product-test.py

# Which of the host tests run: all when empty.
FILTER :=

# test-host: runs the unit tests of Support and of the libraries on macOS with the pinned toolchain.
# `FILTER=SupportTests` runs those of one module, and `FILTER=<suite>` or `FILTER=<suite>.<test>` fewer.
test-host: check-tools
	$(HOST_TESTS) $(if $(FILTER),--filter $(FILTER))

# build-host-tests: builds what test-host runs, and only lists the tests. Not `swift build --build-tests`, whose
# settings differ: each of the two would build everything again after the other.
build-host-tests: check-tools
	$(SWIFT) test list $(HOST_TESTS_FLAGS)

# test-site-format: checks what the host sends to publish the site against the bytes the guest's reader is tested
# with, the paths of the files it sends, and what the tool that sends it says of a lost answer.
test-site-format:
	python3 -I Tests/Build/site-format-test.py
	python3 -I Tests/Build/publish-site-test.py

# test-store-images: has the store library write stores of up to 1 TiB to sparse disk images, and
# reads them with a decoder that shares no code with it.
test-store-images: check-tools
	@rm -rf $(STORE_IMAGES)
	@mkdir -p $(STORE_IMAGES)
	SOMEOS_STORE_IMAGES=$(abspath $(STORE_IMAGES)) $(HOST_TESTS) --filter StoreImageTests
	sh $(STORE_IMAGES_CHECK) $(STORE_READER) $(STORE_IMAGES)

# test-program-disk: installs two builds of a program on a data disk, one after the other, and requires of each that
# a decoder which shares no code with the tool finds the program it was given and nothing else.
test-program-disk: check-tools
	@rm -rf $(PROGRAM_DISK_TEST_DIR)
	@mkdir -p $(PROGRAM_DISK_TEST_DIR)
	set -e; for number in 1 2; do \
		$(MAKE) --no-print-directory program-disk PROGRAMS=stamp STAMP=$$number PROGRAM_DISK_SIZE=$(TEST_DISK_SIZE) \
			PROGRAM_DISK_IMAGE=$(PROGRAM_DISK_TEST_DIR)/programs.img; \
		cp $(INSTALLED_DIR)/stamp.elf $(PROGRAM_DISK_TEST_DIR)/stamp-$$number.elf; \
		python3 -I $(PROGRAM_DISK_CHECK) $(PROGRAM_DISK_TEST_DIR)/programs.img \
			stamp '$(INSTALLED_DESCRIPTION_stamp)' $(PROGRAM_DISK_TEST_DIR)/stamp-$$number.elf; \
	done
	! cmp -s $(PROGRAM_DISK_TEST_DIR)/stamp-1.elf $(PROGRAM_DISK_TEST_DIR)/stamp-2.elf

# test-fixture: compiles every source in $(REJECTED_SOURCES_DIR) with the kernel's flags against
# the kernel's modules, and requires each to fail with the error its first line names. Each is
# compiled as far as SIL, since ownership errors are found after type checking. Drivers fixtures
# are compiled inside that module so they see the same internal declarations as a real driver, and
# Core fixtures inside Core, with the concurrency runtime's module, for the same reason. Domain
# fixtures are built as a typed domain is: the domain rules first, then the compiler against
# someOS alone; and the accepted domain sources must build that way.
test-fixture: $(LIBRARY_MODULES) $(SWIFT_LIBRARY_MODULES) $(PROTOCOL_MODULES) $(DOMAIN_MODULES) $(CONCURRENCY_LIBRARY) $(CONCURRENCY_MODULE) $(DOMAIN_CHECK) \
	| check-tools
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
			*/Domain/*) set -- sh $(DOMAIN_CHECK) --imports '$(SWIFT_LIBRARIES) $(PROTOCOLS)' $(SWIFTC) "$$source" -- \
				$(SWIFTC) $(SWIFT_FLAGS) $(DOMAIN_SEARCH_PATHS) -module-name "$$name" ;; \
			*/Drivers/*) set -- $(SWIFTC) $(SWIFT_FLAGS) $(DRIVERS_SEARCH_PATHS) -module-name Drivers \
				$(DRIVERS_SOURCES) ;; \
			*/Core/*) set -- $(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) $(KERNEL_PACKAGE_FLAGS) -module-name Core \
				$(CORE_SOURCES) ;; \
			*/Product/*) set -- $(SWIFTC) $(SWIFT_FLAGS) -DEFI_KERNEL $(PRODUCT_CORE_SEARCH_PATHS) \
				-module-name "$$name" ;; \
			*) set -- $(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) -module-name "$$name" ;; \
		esac; \
		if "$$@" -emit-sil -o /dev/null "$$source" > "$$log" 2>&1; then \
			echo "REJECTED SOURCE: $$source compiled, but the kernel's flags must reject it"; exit 1; \
		fi; \
		if ! grep -F ": error: " "$$log" | grep -qF -e "$$expected"; then \
			cat "$$log"; \
			echo "REJECTED SOURCE: $$source failed to compile, but not with \"$$expected\""; exit 1; \
		fi; \
		grep -F -e "$$expected" "$$log" | head -n 1; \
		echo "REJECTED SOURCE: $$source rejected with \"$$expected\""; \
	done
	@if [ -z "$(ACCEPTED_DOMAIN_SOURCES)" ]; then echo "ACCEPTED SOURCES: none in Tests/Build/Accepted/Domain"; exit 1; fi
	@for source in $(ACCEPTED_DOMAIN_SOURCES); do \
		name=$$(basename "$$source" .swift); \
		log="$(BUILD_DIR)/fixture/accepted-$$name.log"; \
		if ! sh $(DOMAIN_CHECK) --imports '$(SWIFT_LIBRARIES) $(PROTOCOLS)' $(SWIFTC) "$$source" -- \
			$(SWIFTC) $(SWIFT_FLAGS) $(DOMAIN_SEARCH_PATHS) -module-name "$$name" -emit-sil -o /dev/null "$$source" > "$$log" 2>&1; then \
			cat "$$log"; \
			echo "ACCEPTED SOURCE: $$source did not build as a typed domain"; exit 1; \
		fi; \
		echo "ACCEPTED SOURCE: $$source built as a typed domain"; \
	done
	@if [ -z "$(ACCEPTED_PRODUCT_SOURCES)" ]; then echo "ACCEPTED SOURCES: none in Tests/Build/Accepted/Product"; exit 1; fi
	@for source in $(ACCEPTED_PRODUCT_SOURCES); do \
		name=$$(basename "$$source" .swift); \
		log="$(BUILD_DIR)/fixture/accepted-$$name.log"; \
		if ! $(SWIFTC) $(SWIFT_FLAGS) -DEFI_KERNEL $(PRODUCT_CORE_SEARCH_PATHS) -module-name "$$name" \
			-emit-sil -o /dev/null "$$source" > "$$log" 2>&1; then \
			cat "$$log"; \
			echo "ACCEPTED SOURCE: $$source did not build against the EFI kernels' modules"; exit 1; \
		fi; \
		echo "ACCEPTED SOURCE: $$source built against the EFI kernels' modules"; \
	done

# The directory under build/boot-test that test-boot leaves its logs in; test-boot-smp4 names its
# own.
BOOT_PASS_NAME := pass

# The disk image test-boot gives the block device, made afresh for each run in the run's own
# directory, so that test-boot and test-boot-smp4 never share one.
BOOT_PASS_DISK_IMAGE = $(BUILD_DIR)/boot-test/$(BOOT_PASS_NAME)/disk.img

# QEMU_MACHINE_FLAGS with four cores, for test-boot-smp4.
QEMU_SMP4_FLAGS := $(subst -smp $(QEMU_CORES),-smp 4,$(QEMU_MACHINE_FLAGS))

# test-boot: boots the normal kernel with its zeroed data's probes filled with ones, and expects the
# pass marker and every demonstration's lines: the memory, translation and page lines, the timer
# line, the last tick, the heap's, the threads' and the tasks' lines, then the boxes' and the typed
# domains'. Then checks the exception log for the timer's interrupts, the boxes' own exceptions at
# EL0, the typed domains' contained faults and the returns of preempted domains. The MMIO trace
# shows whether both virtio queue setups follow feature negotiation, and the queue trace that the
# entropy and block devices took their requests as chains of the descriptors the domains asked for.
# The block device's disk is a fresh image: after the boot, the image must hold the scribe's bytes and
# the author's store.
test-boot: $(KERNEL)
	python3 -I $(BUNDLE_CHECK) direct $(BUILD_DIR)
	python3 -I $(CORE_INPUTS_CHECK) direct $(BUILD_DIR)
	mkdir -p $(dir $(BOOT_PASS_DISK_IMAGE))
	python3 -I $(DISK_IMAGE_TOOL) make $(BOOT_PASS_DISK_IMAGE) $(TEST_DISK_SIZE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(BOOT_PASS_DISK_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --expect-line-start '$(BOOT_MEMORY_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		--qemu-arg -trace --qemu-arg enable=virtio_mmio_write_offset \
		--qemu-arg -trace --qemu-arg enable=virtio_mmio_read --qemu-arg -trace --qemu-arg enable=virtqueue_pop \
		--expect-line-start '$(call translation-line,$(KERNEL))' \
		--expect-line-start '$(call page-line,$(KERNEL),$(BOOT_RAM_START),$(BOOT_RAM_END))' \
		--expect-line-start '$(TIMER_LINE_START)' --expect-line-start '$(LAST_TICK_LINE)' \
		--expect-line-start '$(CORES_LINE)' $(cores-line-arguments) \
		--expect-line-start '$(HEAP_REGION_LINE)' --expect-line-start '$(HEAP_COLLECTIONS_LINE)' \
		--expect-line-start '$(HEAP_COPY_LINE)' --expect-line-start '$(HEAP_RETURNED_LINE)' \
		--expect-line-start '$(THREAD_ORDER_LINE)' --expect-line-start '$(THREAD_END_LINE)' \
		--expect-line-start '$(THREAD_SLEEP_LINE)' --expect-line-start '$(THREAD_EVENT_LINE)' \
		--expect-line-start '$(THREAD_JOIN_LINE)' --expect-line-start '$(THREAD_REGISTER_LINE)' \
		--expect-line-start '$(TASK_ACTOR_LINE)' --expect-line-start '$(TASK_GROUP_LINE)' \
		--expect-line-start '$(TASK_SLEEP_LINE)' --expect-line-start '$(TASK_QUEUE_LINE)' \
		--expect-line-start '$(TASK_DURATION_LINE)' --expect-line-start '$(TASK_CANCEL_LINE)' \
		$(call box-line-arguments,$(KERNEL)) $(store-first-line-arguments) \
		$(foreach probe,$(ZEROED_DATA_PROBES),$(call poison-probe,$(KERNEL),$(probe))) \
		$(KERNEL) $(BUILD_DIR)/boot-test/$(BOOT_PASS_NAME)
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(call demonstrations-log-flags,$(KERNEL),$(STORE_DOMAIN_CPU_FAULTS)) \
		$(BUILD_DIR)/boot-test/$(BOOT_PASS_NAME)/qemu.log
	sh Tests/Boot/check-virtio.sh $(BUILD_DIR)/boot-test/$(BOOT_PASS_NAME)/qemu.log
	python3 -I $(DISK_IMAGE_TOOL) check $(BOOT_PASS_DISK_IMAGE)
	python3 -I $(STORE_CHECK) author $(BOOT_PASS_DISK_IMAGE) 1

# The store test's logs and its image.
STORE_TEST_DIR = $(BUILD_DIR)/boot-test/store
STORE_DISK_IMAGE = $(STORE_TEST_DIR)/disk.img

# Both focused paths use the real disk. The storage profile omits the scribe even
# on the valid image used to create refusal cases. The disk profile runs the disk
# demonstration selected by the kernel, with the scribe only on partitioned images
# used by the author. Whole-disk clients and the replayer must never start it.
STORAGE_PROFILE_LINE := $(SYSTEM_NAME): storage test: disk reset, buffers, slots and interrupt lines returned
focused-boot-arguments = --qemu-arg -append --qemu-arg test=$(1) \
	--expect-line-start '$(CORES_LINE)' --expect-line-start '$(DOMAIN_DISK_STATUS_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_END_LINE)' --expect-line-start '$(STORAGE_PROFILE_LINE)' \
	--reject-line-start '$(BOX_TURNOVER_LINE)' --reject-line-start '$(DOMAIN_PAINTER_END_LINE)'
storage-profile-arguments = $(call focused-boot-arguments,storage) --reject-line-start '$(SYSTEM_NAME): domain scribe:'
disk-with-scribe-arguments = $(call focused-boot-arguments,disk) \
	--expect-line-start '$(DOMAIN_SCRIBE_LINE)' --expect-line-start '$(DOMAIN_SCRIBE_END_LINE)'
disk-client-arguments = $(call focused-boot-arguments,disk) --reject-line-start '$(SYSTEM_NAME): domain scribe:'

# Check the actual kernel $(1) and guest directory $(2). Only the deliberate storage
# faults in $(3) are permitted. With no count, even one fault fails the check.
storage-profile-log = sh $(EXCEPTION_LOG_CHECK) --expect power-off --interrupts $(TICK_INTERRUPTS) \
	$(call preemption-point,$(1)) $(if $(3),--domain-faults $(3)) $(2)/qemu.log

# test-store: boots the disk profile three times on one image, which it keeps between the boots as
# `run` does. The first boot formats the store and commits the author's document, though the storage
# domain's first life faults in that commit; the second finds it and commits the next edition. Each goes
# back to the first edition at its end, so the third finds that and goes forward from the second. After
# each, the host reads the store with a program of its own, which requires exactly those revisions, and
# the store's last block in use.
test-store: $(KERNEL)
	mkdir -p $(STORE_TEST_DIR)
	python3 -I $(DISK_IMAGE_TOOL) make $(STORE_DISK_IMAGE) $(TEST_DISK_SIZE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORE_DISK_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(disk-with-scribe-arguments) \
		$(store-first-line-arguments) $(KERNEL) $(STORE_TEST_DIR)/first
	$(call storage-profile-log,$(KERNEL),$(STORE_TEST_DIR)/first,1)
	python3 -I $(STORE_CHECK) author $(STORE_DISK_IMAGE) 1
	python3 -I $(DISK_IMAGE_TOOL) keep $(STORE_DISK_IMAGE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORE_DISK_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(disk-with-scribe-arguments) \
		--expect-line-start '$(STORE_KEPT_LINE)' \
		--expect-line-start '$(STORE_DOCUMENT_LINE)' --expect-line-start '$(STORE_NEXT_COMMIT_LINE)' \
		--expect-line-start '$(STORE_NEXT_READ_LINE)' --expect-line-start '$(STORE_NEXT_UNCHANGED_LINE)' \
		--expect-line-start '$(STORE_NEXT_BACK_LINE)' $(store-line-arguments) $(KERNEL) $(STORE_TEST_DIR)/second
	$(call storage-profile-log,$(KERNEL),$(STORE_TEST_DIR)/second,1)
	python3 -I $(STORE_CHECK) author $(STORE_DISK_IMAGE) 2
	python3 -I $(DISK_IMAGE_TOOL) keep $(STORE_DISK_IMAGE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORE_DISK_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(disk-with-scribe-arguments) \
		--expect-line-start '$(STORE_FORWARD_LINE)' \
		--expect-line-start '$(STORE_THIRD_COMMIT_LINE)' --expect-line-start '$(STORE_THIRD_UNCHANGED_LINE)' \
		--expect-line-start '$(STORE_THIRD_BACK_LINE)' $(store-line-arguments) $(KERNEL) $(STORE_TEST_DIR)/third
	$(call storage-profile-log,$(KERNEL),$(STORE_TEST_DIR)/third,1)
	python3 -I $(STORE_CHECK) author $(STORE_DISK_IMAGE) 3

# test-large-disk: boots the disk profile twice on a disk of 1 TiB, a sparse file, and has the host read
# the store on it after: the same code, the same commits, and a store that reaches the disk's end.
LARGE_DISK_DIR = $(BUILD_DIR)/boot-test/large-disk
LARGE_DISK_IMAGE = $(LARGE_DISK_DIR)/disk.img
test-large-disk: $(KERNEL)
	mkdir -p $(LARGE_DISK_DIR)
	python3 -I $(DISK_IMAGE_TOOL) make $(LARGE_DISK_IMAGE) $(LARGE_DISK_SIZE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(LARGE_DISK_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(disk-with-scribe-arguments) \
		--expect-line-start '$(STORE_LARGE_EMPTY_LINE)' --expect-line-start '$(STORE_FIRST_COMMIT_LINE)' \
		--expect-line-start '$(STORE_FIRST_BACK_LINE)' $(store-line-arguments) $(KERNEL) $(LARGE_DISK_DIR)/first
	$(call storage-profile-log,$(KERNEL),$(LARGE_DISK_DIR)/first,1)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(LARGE_DISK_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(disk-with-scribe-arguments) \
		--expect-line-start '$(STORE_LARGE_KEPT_LINE)' --expect-line-start '$(STORE_NEXT_COMMIT_LINE)' \
		--expect-line-start '$(STORE_NEXT_BACK_LINE)' $(store-line-arguments) $(KERNEL) $(LARGE_DISK_DIR)/second
	$(call storage-profile-log,$(KERNEL),$(LARGE_DISK_DIR)/second,1)
	python3 -I $(DISK_IMAGE_TOOL) check $(LARGE_DISK_IMAGE)
	python3 -I $(STORE_CHECK) author $(LARGE_DISK_IMAGE) 2
	rm -f $(LARGE_DISK_IMAGE)

# The unfit disks' files: what makes and checks their images, the image of a whole store that most are made
# from, the size of the one too short for a store, and one that no disk here has.
UNFIT_DISK_TOOL := Tests/Boot/unfit-disk.py
UNFIT_DISKS_DIR = $(BUILD_DIR)/boot-test/unfit-disks
UNFIT_STORE_IMAGE = $(UNFIT_DISKS_DIR)/store.img
SHORT_DISK_SIZE := 1424K
DIFFERENT_DISK_SIZE := 8M

# unfit-boot: the recipe lines that boot on a disk unfit as $(1) says, $(UNFIT_DISKS_DIR)/$(1).img, with the
# machine flags $(2), and require the storage domain's reason, and that it wrote nothing there.
define unfit-boot
	cp $(UNFIT_DISKS_DIR)/$(1).img $(UNFIT_DISKS_DIR)/disk.img
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(2),$(UNFIT_DISKS_DIR)/disk.img)' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(call unfit-line-arguments,$(1)) \
		$(KERNEL) $(UNFIT_DISKS_DIR)/$(1)
	$(call storage-profile-log,$(KERNEL),$(UNFIT_DISKS_DIR)/$(1))
	python3 -I $(UNFIT_DISK_TOOL) check $(UNFIT_DISKS_DIR)/$(1).img $(UNFIT_DISKS_DIR)/disk.img \
		$(UNFIT_DISKS_DIR)/$(1)/qemu.log

endef

# unfit-store-boot: as unfit-boot, on the disk that $(UNFIT_DISK_TOOL) makes of kind $(1).
define unfit-store-boot
	python3 -I $(UNFIT_DISK_TOOL) make $(1) $(UNFIT_STORE_IMAGE) $(UNFIT_DISKS_DIR)/$(1).img
	$(call unfit-boot,$(1),$(QEMU_MACHINE_FLAGS))
endef

# The boot test's arguments for a disk unfit as $(1) says.
unfit-line-arguments = $(storage-profile-arguments) --qemu-arg -trace --qemu-arg enable=virtqueue_pop \
	--expect-line-start '$(UNFIT_LINE_START) $(unfit-reason-$(1))' \
	--expect-line-start '$(STORE_LOST_LINE)' --expect-line-start '$(STORE_UNSENT_LINE)' \
	--expect-line-start '$(STORE_AUTHOR_END_LINE)' --expect-line-start '$(STORE_READER_END_LINE)' \
	--expect-line-start '$(STORE_STORAGE_END_LINE)'

# test-unfit-disks: boots the storage profile on disks that may hold no store: the null disk, which forgets
# what it is given; one that is read-only, one that cannot make a write durable and one too short, each
# marked as new; and, from the store of a boot before, those that $(UNFIT_DISK_TOOL) breaks. The storage
# domain must say why it opens none, write nothing, and the boot pass without a store. First, the tool that
# keeps a disk from run to run must leave one alone that has another size than it is asked for.
test-unfit-disks: $(KERNEL)
	python3 -IB Tests/Boot/keep-disk.py
	mkdir -p $(UNFIT_DISKS_DIR)
	python3 -I $(DISK_IMAGE_TOOL) make $(UNFIT_STORE_IMAGE) $(TEST_DISK_SIZE)
	cp $(UNFIT_STORE_IMAGE) $(UNFIT_DISKS_DIR)/disk.img
	! python3 -I $(DISK_IMAGE_TOOL) keep $(UNFIT_DISKS_DIR)/disk.img $(DIFFERENT_DISK_SIZE)
	cmp $(UNFIT_STORE_IMAGE) $(UNFIT_DISKS_DIR)/disk.img
	python3 -I $(DISK_IMAGE_TOOL) make $(UNFIT_DISKS_DIR)/read-only.img $(TEST_DISK_SIZE)
	python3 -I $(DISK_IMAGE_TOOL) make $(UNFIT_DISKS_DIR)/no-flush.img $(TEST_DISK_SIZE)
	python3 -I $(DISK_IMAGE_TOOL) make $(UNFIT_DISKS_DIR)/short.img $(SHORT_DISK_SIZE)
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(call unfit-line-arguments,null) \
		$(KERNEL) $(UNFIT_DISKS_DIR)/null
	$(call storage-profile-log,$(KERNEL),$(UNFIT_DISKS_DIR)/null)
	python3 -I $(UNFIT_DISK_TOOL) trace $(UNFIT_DISKS_DIR)/null/qemu.log
	$(call unfit-boot,read-only,$(subst $(NULL_DISK),$(NULL_DISK)$(comma)read-only=on,$(QEMU_MACHINE_FLAGS)))
	$(call unfit-boot,no-flush,$(subst drive=disk,drive=disk$(comma)config-wce=off$(comma)write-cache=off,$(QEMU_MACHINE_FLAGS)))
	$(call unfit-boot,short,$(QEMU_MACHINE_FLAGS))
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(UNFIT_STORE_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(store-first-line-arguments) \
		$(storage-profile-arguments) $(KERNEL) $(UNFIT_DISKS_DIR)/store
	$(call storage-profile-log,$(KERNEL),$(UNFIT_DISKS_DIR)/store,1)
	python3 -I $(STORE_CHECK) author $(UNFIT_STORE_IMAGE) 1
	$(foreach kind,first-version later-version two-stores grown torn-mark other-mark,$(call unfit-store-boot,$(kind)))

# test-storage-faults: boots a kernel whose storage domain, after the boot's own round, faults in the
# author's commit in three more rounds on the same store: before the first flush, with the superblock
# on its way to the disk domain, and once the commit is done but not answered. The author must find
# its commit not done after the first and done after the other two, and never repeat a done one; the
# host then finds exactly the revisions of four rounds, as of four boots. The boot must pass, with the
# disk domain living through each round and every page, slot and buffer back.
STORAGE_FAULTS_DIR = $(BUILD_DIR)/boot-test/storage-faults
STORAGE_FAULTS_IMAGE = $(STORAGE_FAULTS_DIR)/disk.img
STORAGE_FAULTS_ROUNDS := 4
test-storage-faults:
	@$(MAKE) --no-print-directory selftest-kernel-storage-faults
	mkdir -p $(STORAGE_FAULTS_DIR)
	python3 -I $(DISK_IMAGE_TOOL) make $(STORAGE_FAULTS_IMAGE) $(TEST_DISK_SIZE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORAGE_FAULTS_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(store-first-line-arguments) \
		--expect-line-start '$(STORE_NOT_REPEATED_LINE)' --expect-line-start '$(STORE_LIVES_FLUSH_LINE)' \
		--expect-line-start '$(STORE_LIVES_QUEUED_LINE)' --expect-line-start '$(STORE_LIVES_ANSWER_LINE)' \
		$(disk-with-scribe-arguments) \
		$(BUILD_DIR)/selftest-storage-faults/kernel.elf $(STORAGE_FAULTS_DIR)
	sh Tests/Boot/check-storage-lives.sh $(STORAGE_FAULTS_DIR)/serial.log
	$(call storage-profile-log,$(BUILD_DIR)/selftest-storage-faults/kernel.elf,$(STORAGE_FAULTS_DIR),$(STORAGE_FAULTS_DOMAIN_CPU_FAULTS))
	python3 -I $(STORE_CHECK) author $(STORAGE_FAULTS_IMAGE) $(STORAGE_FAULTS_ROUNDS)

# test-storage-limits: boots a kernel that gives the hoarder a store of its own over a whole disk, marked
# as new. A storage domain that may make no store must refuse it first, and leave the mark for the next.
# The hoarder must reach every limit of the storage domain, then all at once, each an error it gets; one
# more line of the kernel says how much heap that took. No typed domain may fault that does not in every
# boot, and the host must find the hoarder's commits.
STORAGE_LIMITS_DIR = $(BUILD_DIR)/boot-test/storage-limits
STORAGE_LIMITS_IMAGE = $(STORAGE_LIMITS_DIR)/disk.img
STORAGE_LIMITS_TIMEOUT_SECONDS := 60
test-storage-limits:
	@$(MAKE) --no-print-directory selftest-kernel-storage-limits
	mkdir -p $(STORAGE_LIMITS_DIR)
	python3 -I $(DISK_IMAGE_TOOL) whole $(STORAGE_LIMITS_IMAGE) $(STORAGE_LIMITS_DISK_SIZE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORAGE_LIMITS_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(STORAGE_LIMITS_TIMEOUT_SECONDS) \
		--expect-line-start '$(LIMITS_UNTRUSTED_LINE)' \
		--expect-line-start '$(LIMITS_EMPTY_LINE)' --expect-line-start '$(LIMITS_OBJECT_LINE)' \
		--expect-line-start '$(LIMITS_TRANSACTION_LINE)' --expect-line-start '$(LIMITS_POLICY_LINE)' \
		--expect-line-start '$(LIMITS_COLLECTION_LINE)' --expect-line-start '$(LIMITS_SESSIONS_LINE)' \
		--expect-line-start '$(LIMITS_TOGETHER_LINE)' \
		--expect-line-start '$(LIMITS_END_LINE)' --expect-line-start '$(STORE_SERVED_LINE)' \
		--expect-line-start '$(STORE_STORAGE_END_LINE)' $(disk-client-arguments) \
		$(BUILD_DIR)/selftest-storage-limits/kernel.elf $(STORAGE_LIMITS_DIR)
	$(call storage-profile-log,$(BUILD_DIR)/selftest-storage-limits/kernel.elf,$(STORAGE_LIMITS_DIR))
	python3 -I $(STORE_CHECK) hoarder $(STORAGE_LIMITS_IMAGE)

# test-storage-space: boots a kernel that gives the churner a store of its own over a small disk, and has it
# commit many times what that holds, in four rounds. In three the storage domain's first life faults while it
# makes room. Every round must end with no commit lost and none done twice, and the host must find the same. The
# inspector has the store read meanwhile, and must find it whole in each round, though its scrubs give way.
STORAGE_SPACE_DIR = $(BUILD_DIR)/boot-test/storage-space
STORAGE_SPACE_IMAGE = $(STORAGE_SPACE_DIR)/disk.img
STORAGE_SPACE_TIMEOUT_SECONDS := 180
STORAGE_SPACE_ROUNDS := 4
test-storage-space:
	@$(MAKE) --no-print-directory selftest-kernel-storage-space
	mkdir -p $(STORAGE_SPACE_DIR)
	python3 -I $(DISK_IMAGE_TOOL) whole $(STORAGE_SPACE_IMAGE) $(STORAGE_SPACE_DISK_SIZE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORAGE_SPACE_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(STORAGE_SPACE_TIMEOUT_SECONDS) \
		--expect-line-start '$(SPACE_CHURN_LINE)' --expect-line-start '$(SPACE_LOST_LINE)' \
		--expect-line-start '$(SPACE_FULL_LINE)' --expect-line-start '$(SPACE_UNPINNED_LINE)' \
		--expect-line-start '$(SPACE_WAIT_LINE)' --expect-line-start '$(SPACE_STORED_LINE)' \
		--expect-line-start '$(SPACE_DONE_LINE)' \
		--expect-line-start '$(SPACE_FREED_LINE)' --expect-line-start '$(SPACE_FIRST_FAULT_LINE)' \
		--expect-line-start '$(SPACE_LATER_FAULT_LINE)' --expect-line-start '$(SPACE_AWAITED_FAULT_LINE)' \
		--expect-line-start '$(STORE_SERVED_LINE)' $(disk-client-arguments) \
		--expect-line-start '$(RECOVERY_ANEW_LINE)' --reject-line-start '$(SPACE_LOSS_LINE)' \
		$(BUILD_DIR)/selftest-storage-space/kernel.elf $(STORAGE_SPACE_DIR)
	$(call storage-profile-log,$(BUILD_DIR)/selftest-storage-space/kernel.elf,$(STORAGE_SPACE_DIR),$(STORAGE_SPACE_DOMAIN_CPU_FAULTS))
	test "$$(grep -c '^$(SPACE_DONE_LINE)' $(STORAGE_SPACE_DIR)/serial.log)" = $(STORAGE_SPACE_ROUNDS)
	test "$$(grep -c '^$(RECOVERY_SETTLED_LINE)' $(STORAGE_SPACE_DIR)/serial.log)" = $(STORAGE_SPACE_ROUNDS)
	python3 -I $(STORE_CHECK) churner $(STORAGE_SPACE_IMAGE) $(STORAGE_SPACE_ROUNDS)

# test-large-values: boots a kernel that gives the streamer a store of its own over a disk that holds two of its
# films, and has it make one commit in each of four rounds. In three the storage domain's first life faults, while
# it makes room for what is written or in the commit that renames a film. Each commit must be there once, with every byte, and the host
# must find the same.
LARGE_VALUES_DIR = $(BUILD_DIR)/boot-test/large-values
LARGE_VALUES_IMAGE = $(LARGE_VALUES_DIR)/disk.img
LARGE_VALUES_TIMEOUT_SECONDS := 180
LARGE_VALUES_ROUNDS := 4
test-large-values:
	@$(MAKE) --no-print-directory selftest-kernel-large-values
	mkdir -p $(LARGE_VALUES_DIR)
	python3 -I $(DISK_IMAGE_TOOL) whole $(LARGE_VALUES_IMAGE) $(LARGE_VALUES_DISK_SIZE)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(LARGE_VALUES_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(LARGE_VALUES_TIMEOUT_SECONDS) \
		--expect-line-start '$(LARGE_REWRITE_LINE)' --expect-line-start '$(LARGE_FILM_LINE)' \
		--expect-line-start '$(LARGE_REFUSED_LINE)' --expect-line-start '$(LARGE_CANCELLED_LINE)' \
		--expect-line-start '$(LARGE_BACK_LINE)' --expect-line-start '$(LARGE_CUT_LINE)' --expect-line-start '$(LARGE_LOST_LINE)' \
		--expect-line-start '$(LARGE_DONE_LINE)' --expect-line-start '$(SPACE_FREED_LINE)' \
		--expect-line-start '$(LARGE_ROOM_FAULT_LINE)' --expect-line-start '$(LARGE_QUEUED_FAULT_LINE)' \
		--expect-line-start '$(LARGE_UNDONE_FAULT_LINE)' \
		--expect-line-start '$(STORE_SERVED_LINE)' $(disk-client-arguments) \
		$(BUILD_DIR)/selftest-large-values/kernel.elf $(LARGE_VALUES_DIR)
	$(call storage-profile-log,$(BUILD_DIR)/selftest-large-values/kernel.elf,$(LARGE_VALUES_DIR),$(LARGE_VALUES_DOMAIN_CPU_FAULTS))
	test "$$(grep -c '^$(LARGE_DONE_LINE)' $(LARGE_VALUES_DIR)/serial.log)" = $(LARGE_VALUES_ROUNDS)
	python3 -I $(STORE_CHECK) streamer $(LARGE_VALUES_IMAGE) $(LARGE_VALUES_ROUNDS)

# test-storage-pieces: boots the disk profile $(STORAGE_PIECES_BOOT_COUNT) times on an image that the library's
# tests made, of a store with no two free blocks side by side. What the author stores then lies in pieces, and
# stays whole while the storage domain makes room. The host finds it so, and all that the image held before.
STORAGE_PIECES_DIR = $(BUILD_DIR)/boot-test/storage-pieces
STORAGE_PIECES_IMAGE = $(STORAGE_PIECES_DIR)/disk.img
STORAGE_PIECES_BOOT_COUNT := 5
test-storage-pieces: $(KERNEL)
	mkdir -p $(STORAGE_PIECES_DIR)
	SOMEOS_STORE_IMAGES=$(abspath $(STORAGE_PIECES_DIR)) $(HOST_TESTS) --filter StoreImageTests.aStoreWithHolesAlone
	python3 -I $(DISK_IMAGE_TOOL) make $(STORAGE_PIECES_IMAGE) $(TEST_DISK_SIZE)
	dd if=$(STORAGE_PIECES_DIR)/holes.img of=$(STORAGE_PIECES_IMAGE) bs=1m skip=1 seek=1 conv=notrunc
	boot=0; while [ $$boot -lt $(STORAGE_PIECES_BOOT_COUNT) ]; do \
		boot=$$((boot + 1)); \
		QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORAGE_PIECES_IMAGE))' \
			sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(disk-with-scribe-arguments) \
			--expect-line-start '$(STORE_SERVED_LINE)' $(KERNEL) $(STORAGE_PIECES_DIR)/$$boot || exit 1; \
		$(call storage-profile-log,$(KERNEL),$(STORAGE_PIECES_DIR)/$$boot,1) || exit 1; \
	done
	grep '^$(SPACE_FREED_LINE)' $(STORAGE_PIECES_DIR)/*/serial.log
	python3 -I $(DISK_IMAGE_TOOL) check $(STORAGE_PIECES_IMAGE)
	python3 -I $(STORE_CHECK) holed-author $(STORAGE_PIECES_IMAGE) $(STORAGE_PIECES_BOOT_COUNT)

# test-storage-recovery: damages one copy of everything that an image of the library's tests has twice, and one value,
# and boots a kernel whose inspector has the store read: alone with the storage domain first, and then beside the author
# and the reader. It must find exactly what was damaged, each time, and the host every copy as it was before.
STORAGE_RECOVERY_DIR = $(BUILD_DIR)/boot-test/storage-recovery
STORAGE_RECOVERY_IMAGE = $(STORAGE_RECOVERY_DIR)/disk.img
STORAGE_RECOVERY_LINES = $(STORAGE_RECOVERY_DIR)/expected.txt
STORAGE_DAMAGE := Tests/Boot/damage-store.py
test-storage-recovery:
	@$(MAKE) --no-print-directory selftest-kernel-storage-recovery
	mkdir -p $(STORAGE_RECOVERY_DIR)
	SOMEOS_STORE_IMAGES=$(abspath $(STORAGE_RECOVERY_DIR)) $(HOST_TESTS) --filter StoreImageTests.anObjectInPieces
	python3 -I $(DISK_IMAGE_TOOL) make $(STORAGE_RECOVERY_IMAGE) $(TEST_DISK_SIZE)
	dd if=$(STORAGE_RECOVERY_DIR)/pieces.img of=$(STORAGE_RECOVERY_IMAGE) bs=1m skip=1 seek=1 conv=notrunc
	python3 -I $(STORAGE_DAMAGE) damage $(STORAGE_RECOVERY_IMAGE) $(STORAGE_RECOVERY_LINES)
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORAGE_RECOVERY_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(RECOVERY_SETTLED_LINE)' --expect-line-start '$(STORE_SERVED_LINE)' \
		--expect-line-start '$(STORE_NO_DOCUMENT_LINE)' $(disk-with-scribe-arguments) \
		$(BUILD_DIR)/selftest-storage-recovery/kernel.elf $(STORAGE_RECOVERY_DIR)
	$(call storage-profile-log,$(BUILD_DIR)/selftest-storage-recovery/kernel.elf,$(STORAGE_RECOVERY_DIR),1)
	python3 -I $(STORAGE_DAMAGE) check $(STORAGE_RECOVERY_DIR)/pieces.img $(STORAGE_RECOVERY_IMAGE) \
		$(STORAGE_RECOVERY_LINES) $(STORAGE_RECOVERY_DIR)/serial.log

# test-storage-trace: has the store's library go through at least 100,000 random steps in four sessions, with losses of
# power, refusals, lack of room and damage, and checks after each that nothing committed is lost. What goes wrong is
# shortened and left in $(STORAGE_TRACE_DIR). `make test` leaves this out, and does a short run of the same in
# test-host. `SEEDS=100-500` runs other traces, and `TRACE=<file>` the one that is in a file.
STORAGE_TRACE_DIR = $(BUILD_DIR)/storage-trace
SEEDS :=
TRACE :=
test-storage-trace: check-tools
ifeq ($(TRACE),)
	mkdir -p $(STORAGE_TRACE_DIR)
	SOMEOS_STORE_TRACES=$(abspath $(STORAGE_TRACE_DIR)) SOMEOS_STORE_SEEDS=$(SEEDS) \
		$(HOST_TESTS) --filter TraceTests.aLongRunGoesWell
else
	SOMEOS_STORE_TRACE=$(abspath $(TRACE)) $(HOST_TESTS) --filter TraceTests.theTraceOfAFileGoesWell
endif

# test-storage-replay: has the library's tests write traces of the same kind into a store, and boots a kernel whose
# replayer does them in four rounds through the storage domain, which faults in the middle of each. The host then finds
# each collection at the revision the replayer says, and every copy of everything whole.
STORAGE_REPLAY_DIR = $(BUILD_DIR)/boot-test/storage-replay
STORAGE_REPLAY_IMAGE = $(STORAGE_REPLAY_DIR)/disk.img
STORAGE_REPLAY_DISK_SIZE := 6M
STORAGE_REPLAY_TIMEOUT_SECONDS := 120
test-storage-replay:
	@$(MAKE) --no-print-directory selftest-kernel-storage-replay
	mkdir -p $(STORAGE_REPLAY_DIR)
	SOMEOS_STORE_IMAGES=$(abspath $(STORAGE_REPLAY_DIR)) $(HOST_TESTS) --filter StoreImageTests.aStoreOfTraces
	python3 -I $(DISK_IMAGE_TOOL) make $(STORAGE_REPLAY_IMAGE) $(STORAGE_REPLAY_DISK_SIZE)
	dd if=$(STORAGE_REPLAY_DIR)/traces.img of=$(STORAGE_REPLAY_IMAGE) bs=1m skip=1 seek=1 conv=notrunc
	QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORAGE_REPLAY_IMAGE))' \
		sh $(BOOT_TEST) --expect pass --timeout $(STORAGE_REPLAY_TIMEOUT_SECONDS) \
		--expect-line-start '$(REPLAY_DONE_LINE) 0:' --expect-line-start '$(REPLAY_DONE_LINE) 1:' \
		--expect-line-start '$(REPLAY_DONE_LINE) 2:' --expect-line-start '$(REPLAY_DONE_LINE) 3:' \
		--expect-line-start '$(REPLAY_QUEUED_FAULT_LINE)' --expect-line-start '$(REPLAY_ROOM_FAULT_LINE)' \
		--expect-line-start '$(REPLAY_FLUSH_FAULT_LINE)' --expect-line-start '$(REPLAY_ANSWER_FAULT_LINE)' \
		--expect-line-start '$(STORE_SERVED_LINE)' $(disk-client-arguments) \
		$(BUILD_DIR)/selftest-storage-replay/kernel.elf $(STORAGE_REPLAY_DIR)
	$(call storage-profile-log,$(BUILD_DIR)/selftest-storage-replay/kernel.elf,$(STORAGE_REPLAY_DIR),$(STORAGE_REPLAY_DOMAIN_CPU_FAULTS))
	python3 -I $(STORE_CHECK) replayer $(STORAGE_REPLAY_IMAGE) $(STORAGE_REPLAY_DIR)/serial.log

# test-storage-boots: boots the normal kernel $(STORAGE_BOOT_COUNT) times on one small image, as `make run`
# would over a long time: many times the commits it has room for. `make test` leaves it out, as it takes half an
# hour.
STORAGE_BOOTS_DIR = $(BUILD_DIR)/boot-test/storage-boots
STORAGE_BOOTS_IMAGE = $(STORAGE_BOOTS_DIR)/disk.img
STORAGE_BOOT_COUNT := 300
# Far more than a boot takes, to allow for a heavily loaded host.
STORAGE_BOOTS_TIMEOUT_SECONDS := 60
test-storage-boots: $(KERNEL)
	mkdir -p $(STORAGE_BOOTS_DIR)
	python3 -I $(DISK_IMAGE_TOOL) make $(STORAGE_BOOTS_IMAGE) $(TEST_DISK_SIZE)
	boot=0; while [ $$boot -lt $(STORAGE_BOOT_COUNT) ]; do \
		boot=$$((boot + 1)); \
		QEMU_MACHINE_FLAGS='$(call with-disk-image,$(QEMU_MACHINE_FLAGS),$(STORAGE_BOOTS_IMAGE))' \
			sh $(BOOT_TEST) --expect pass --timeout $(STORAGE_BOOTS_TIMEOUT_SECONDS) \
			--expect-line-start '$(STORE_SERVED_LINE)' $(KERNEL) $(STORAGE_BOOTS_DIR) || exit 1; \
	done
	python3 -I $(STORE_CHECK) old-author $(STORAGE_BOOTS_IMAGE) $(STORAGE_BOOT_COUNT)

# The display test's files: its logs, the monitor's socket and the screenshot, and the script that
# takes the screenshot and checks it.
DISPLAY_TEST_DIR = $(BUILD_DIR)/boot-test/display
DISPLAY_MONITOR = $(DISPLAY_TEST_DIR)/monitor.sock
DISPLAY_SCREENSHOT = $(DISPLAY_TEST_DIR)/screen.ppm
DISPLAY_CHECK := Tests/Boot/check-display.py
DISPLAY_BIRD := $(DOMAIN_FOLDER_Painter)/SwiftBird.swift

# with-monitor: the machine flags $(1) with QEMU's monitor on the socket $(2), for a test to send it
# commands, instead of none.
with-monitor = $(subst -monitor none,-monitor unix:$(2)$(comma)server=on$(comma)wait=off,$(1))

GRAPHICS_DIR = $(BUILD_DIR)/graphics
GRAPHICS_KERNEL = $(GRAPHICS_DIR)/kernel.elf

# graphics-kernel: builds the standalone graphics profile.
graphics-kernel:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(GRAPHICS_DIR) VARIANT_DEFINES=-DGRAPHICS_DEMO PROGRAM_PROFILE=empty

# Keep interactive serial I/O in the terminal's foreground process group for both windowed demos.
# run-graphics: shows the graphics samples for thirty seconds on a disposable machine.
run-graphics: graphics-kernel
	timeout --foreground -k 2 60 $(QEMU) $(call with-window,$(QEMU_MACHINE_FLAGS)) -serial stdio \
		-kernel $(GRAPHICS_KERNEL) -append graphics=watch

# run-layers: holds the overlapping postcards in a QEMU window for thirty seconds.
run-layers: graphics-kernel
	timeout --foreground -k 2 60 $(QEMU) $(call with-window,$(QEMU_MACHINE_FLAGS)) -serial stdio \
		-kernel $(GRAPHICS_KERNEL) -append graphics=watch-layers

# run-pointer: drag either card, click to animate, press Escape to close the focused client.
POINTER ?= tablet
run-pointer: graphics-kernel
	timeout --foreground -k 2 120 $(QEMU) $(call with-window,$(QEMU_MACHINE_FLAGS)) -serial stdio \
		-device virtio-keyboard-device -device virtio-$(POINTER)-device -kernel $(GRAPHICS_KERNEL) -append graphics=pointer

# test-pointer: exercise both device orders, supervised input recovery and keyboard-only operation.
test-pointer: graphics-kernel
	python3 -I Tests/Boot/check-pointer.py $(GRAPHICS_KERNEL) $(BOOT_TIMEOUT_SECONDS) \
		$(call preemption-point,$(GRAPHICS_KERNEL)) --cores $(QEMU_CORES) --interrupts $(TICK_INTERRUPTS)

DESKTOP_DIR = $(BUILD_DIR)/desktop
DESKTOP_KERNEL = $(DESKTOP_DIR)/kernel.elf
DESKTOP_WINDOW = $(DESKTOP_DIR)/fit-window

$(DESKTOP_WINDOW): Tools/DesktopWindow.swift
	@mkdir -p $(@D)
	$(SWIFTC) -parse-as-library -sdk "$(MACOS_SDK)" $< -o $@

# desktop-kernel: the graphical workspace carries the same command programs as the EFI product.
desktop-kernel:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(DESKTOP_DIR) \
		VARIANT_DEFINES="-DGRAPHICS_DEMO -DDESKTOP_DEMO" PROGRAM_PROFILE=product

# run-desktop: close both windows to power off. Override the initial RESOLUTION=1280x720.
run-desktop: desktop-kernel $(DESKTOP_WINDOW)
	python3 -I Tools/run-desktop.py $(DESKTOP_KERNEL) $(DESKTOP_WINDOW) "$(POINTER)"

# test-desktop: drive the desktop with physical keys and absolute pointer events.
test-desktop: desktop-kernel $(DESKTOP_WINDOW)
	$(DESKTOP_WINDOW) --self-test
	python3 -I $(BUNDLE_CHECK) product $(DESKTOP_DIR)
	python3 -I Tests/Boot/check-desktop.py $(DESKTOP_KERNEL) 60 \
		$(call preemption-point,$(DESKTOP_KERNEL)) --cores $(QEMU_CORES) --interrupts $(TICK_INTERRUPTS)

# run-layer-viewer: opens the common scene in a single AppKit window. Click to move the front card.
run-layer-viewer: check-tools
	$(SWIFT) run $(HOST_TESTS_FLAGS) LayerViewer

# layer-reference: compares incremental and complete software frames before color conversion.
layer-reference: check-tools
	mkdir -p $(GRAPHICS_DIR)
	$(SWIFT) run $(HOST_TESTS_FLAGS) LayerViewer --verify $(GRAPHICS_DIR)

# test-layers: compares the two clients' frames and display recovery with the hosted viewer.
test-layers: graphics-kernel layer-reference
	python3 -I Tests/Boot/check-layers.py $(GRAPHICS_KERNEL) $(BOOT_TIMEOUT_SECONDS) \
		$(call preemption-point,$(GRAPHICS_KERNEL)) --cores $(QEMU_CORES) --interrupts $(TICK_INTERRUPTS)

# test-graphics: captures the acknowledged graphics frame and checks pixels and resource returns.
test-graphics: graphics-kernel
	python3 -I $(BUNDLE_CHECK) empty $(GRAPHICS_DIR)
	python3 -I Tests/Boot/check-graphics.py $(GRAPHICS_KERNEL) $(BOOT_TIMEOUT_SECONDS) \
		$(call preemption-point,$(GRAPHICS_KERNEL)) --cores $(QEMU_CORES) --interrupts $(TICK_INTERRUPTS)

# test-display: boots the normal kernel with its monitor on a socket. While the boot runs, the
# display script waits for the compositor's word that the last frame is shown, through the
# display's second life, and has the monitor take a screenshot, which the kernel's one-second hold
# leaves time for; the boot must pass, the kernel saying the frame the compositor let go of waited
# for the device's reset. Then every pixel of the screenshot must be the painter's last frame, the
# Swift bird and the full bar under it, drawn again by the script: the frames reached the screen
# through the display's next life after its first faulted.
test-display: $(KERNEL)
	mkdir -p $(DISPLAY_TEST_DIR)
	rm -f $(DISPLAY_TEST_DIR)/serial-raw.log $(DISPLAY_MONITOR) $(DISPLAY_SCREENSHOT)
	python3 -I $(DISPLAY_CHECK) capture $(DISPLAY_TEST_DIR)/serial-raw.log $(DISPLAY_MONITOR) \
		'$(DOMAIN_COMPOSITOR_LINE)' $(DISPLAY_SCREENSHOT) $(BOOT_TIMEOUT_SECONDS) & \
	QEMU_MACHINE_FLAGS='$(call with-monitor,$(QEMU_MACHINE_FLAGS),$(DISPLAY_MONITOR))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(DOMAIN_COMPOSITOR_LINE)' --expect-line-start '$(DISPLAY_KEPT_LINE)' \
		$(KERNEL) $(DISPLAY_TEST_DIR); \
	booted=$$?; wait $$!; captured=$$?; [ $$booted -eq 0 ] && [ $$captured -eq 0 ]
	python3 -I $(DISPLAY_CHECK) check $(DISPLAY_SCREENSHOT) $(DISPLAY_BIRD)

# test-display-refused: boots the normal kernel with a GPU whose screen is 800x600. The display
# refuses it and ends with no fault, so its supervisor starts no second life; the boot must still
# pass, the compositor finding no display, the painter losing the compositor, and every page,
# buffer and line of the driver domains coming back.
test-display-refused: $(KERNEL)
	QEMU_MACHINE_FLAGS='$(call with-screen-800x600,$(QEMU_MACHINE_FLAGS))' \
		sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(DISPLAY_REFUSED_MODE_LINE)' --expect-line-start '$(COMPOSITOR_NO_DISPLAY_LINE)' \
		--expect-line-start '$(PAINTER_NO_COMPOSITOR_LINE)' --expect-line-start '$(DOMAINS_UNDER_DRIVERS_LINE)' \
		$(KERNEL) $(BUILD_DIR)/boot-test/display-refused

# test-disk-departures: boots a kernel whose disk, after the boot's own round, leaves on purpose in
# three more rounds, around the scribe's write: before receiving it, with it received and with it
# served. The scribe must find its answer's channel closed each time and end, and the boot pass,
# with the device reset and every page back after each round.
test-disk-departures:
	@$(MAKE) --no-print-directory selftest-kernel-disk-departures
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(DISK_DEPARTURE_BEFORE_LINE)' --expect-line-start '$(DISK_LEFT_BEFORE_LINE)' \
		--expect-line-start '$(DISK_DEPARTURE_RECEIVED_LINE)' --expect-line-start '$(DISK_LEFT_RECEIVED_LINE)' \
		--expect-line-start '$(DISK_DEPARTURE_SERVED_LINE)' --expect-line-start '$(DISK_LEFT_SERVED_LINE)' \
		--expect-line-start '$(SCRIBE_LOST_DISK_LINE)' --expect-line-start '$(DOMAINS_UNDER_DRIVERS_LINE)' \
		$(BUILD_DIR)/selftest-disk-departures/kernel.elf $(BUILD_DIR)/boot-test/disk-departures
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-disk-departures/kernel.elf) \
		$(BUILD_DIR)/boot-test/disk-departures/qemu.log

# test-net: exchanges Ethernet frames over loopback and restarts the two-queue driver.
test-net:
	python3 -I Tests/Network/wire-test.py
	@$(MAKE) --no-print-directory selftest-kernel-net
	python3 -I $(BUNDLE_CHECK) empty $(BUILD_DIR)/selftest-net
	python3 -I Tests/Network/wire.py "$(QEMU)" $(BUILD_DIR)/selftest-net/kernel.elf \
		$(call preemption-point,$(BUILD_DIR)/selftest-net/kernel.elf) $(QEMU_MACHINE_FLAGS)

# test-tcp: a scripted peer opens TCP connections to the network service, across a crash of its driver.
# Then the host's own sockets do the same through QEMU's user network.
test-tcp:
	@$(MAKE) --no-print-directory selftest-kernel-tcp
	python3 -I $(BUNDLE_CHECK) empty $(BUILD_DIR)/selftest-tcp
	python3 -I Tests/Network/tcp.py "$(QEMU)" $(BUILD_DIR)/selftest-tcp/kernel.elf \
		$(call preemption-point,$(BUILD_DIR)/selftest-tcp/kernel.elf) $(QEMU_MACHINE_FLAGS)
	python3 -I Tests/Network/host-client.py "$(QEMU)" $(BUILD_DIR)/selftest-tcp/kernel.elf \
		$(call preemption-point,$(BUILD_DIR)/selftest-tcp/kernel.elf) $(QEMU_MACHINE_FLAGS)

# test-short-replies: boots a kernel whose virtio devices say they wrote a byte less than they did.
# Each driver must read only what its device says it wrote: the entropy domain finds its page short,
# the disk trusts no status, and the display, its screen's information long enough, finds its next
# response short of a header and ends. The boot must pass, with every page, buffer and line back.
test-short-replies:
	@$(MAKE) --no-print-directory selftest-kernel-short-replies
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(SHORT_ENTROPY_LINE)' --expect-line-start '$(SHORT_DISK_STATUS_LINE)' \
		--expect-line-start '$(SHORT_SCRIBE_LINE)' --expect-line-start '$(DOMAIN_DISPLAY_MODE_LINE)' \
		--expect-line-start '$(SHORT_DISPLAY_LINE)' --expect-line-start '$(COMPOSITOR_NO_DISPLAY_LINE)' \
		--expect-line-start '$(DOMAINS_UNDER_DRIVERS_LINE)' \
		$(BUILD_DIR)/selftest-short-replies/kernel.elf $(BUILD_DIR)/boot-test/short-replies

# test-boot-smp4: test-boot on four cores, the most the other boot tests' two leave untried: every
# line the same, the cores' line saying four. Its logs are in build/boot-test/pass-smp4.
test-boot-smp4: $(KERNEL)
	@$(MAKE) --no-print-directory test-boot QEMU_MACHINE_FLAGS='$(QEMU_SMP4_FLAGS)' BOOT_PASS_NAME=pass-smp4

# test-boot-max: boots the normal kernel on QEMU's `max` CPU, and expects what test-boot expects: the
# boot stub's registers suit a CPU with more addresses, the 52-bit form of the granule and the
# features SCTLR_EL1's constant leaves off.
test-boot-max: $(KERNEL)
	sh $(BOOT_TEST) --expect pass --expect-line-start '$(BOOT_MEMORY_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(call translation-line,$(KERNEL))' --expect-line-start '$(LAST_TICK_LINE)' \
		--qemu-arg -cpu --qemu-arg $(MAX_CPU) $(KERNEL) $(BUILD_DIR)/boot-test/max
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(call demonstrations-log-flags,$(KERNEL)) \
		$(BUILD_DIR)/boot-test/max/qemu.log

# test-panic: boots a kernel built to panic on purpose after its ticks, and expects that panic, the
# timer's interrupts before it and its power-off.
test-panic:
	@$(MAKE) --no-print-directory selftest-kernel-panic
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --expect-reason '$(SELFTEST_PANIC_REASON)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-panic/kernel.elf $(BUILD_DIR)/boot-test/panic
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-panic/kernel.elf) \
		$(BUILD_DIR)/boot-test/panic/qemu.log

# test-hang: boots a kernel built to halt on purpose, and expects a hang after the banner with no
# exception taken.
test-hang:
	@$(MAKE) --no-print-directory selftest-kernel-hang
	sh $(BOOT_TEST) --expect hang --expect-line-start '$(BANNER_LINE_START)' --timeout $(HANG_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-hang/kernel.elf $(BUILD_DIR)/boot-test/hang
	sh $(EXCEPTION_LOG_CHECK) --expect none $(BUILD_DIR)/boot-test/hang/qemu.log

# test-trap: boots a kernel built to fail a run-time check on purpose, and expects the panic line
# of that trap, with the trap's syndrome at its end, then the power-off.
test-trap:
	@$(MAKE) --no-print-directory selftest-kernel-trap
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-trap/kernel.elf $(BUILD_DIR)/boot-test/trap
	sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(TRAP_EXCEPTION_NAME)' $(BUILD_DIR)/boot-test/trap/qemu.log
	sh Tests/Boot/check-fault.sh trap $(BUILD_DIR)/boot-test/trap $(BUILD_DIR)/selftest-trap/kernel.elf \
		"$(LLVM_NM)" "$(LLVM_SYMBOLIZER)"

# test-fault: boots a kernel built to read the upper half, which nothing maps, and expects its half
# line, the panic line of the data abort, then the power-off.
test-fault:
	@$(MAKE) --no-print-directory selftest-kernel-fault
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-fault/kernel.elf $(BUILD_DIR)/boot-test/fault
	sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(FAULT_EXCEPTION_NAME)' $(BUILD_DIR)/boot-test/fault/qemu.log
	sh Tests/Boot/check-fault.sh fault $(BUILD_DIR)/boot-test/fault $(BUILD_DIR)/selftest-fault/kernel.elf \
		"$(LLVM_NM)" "$(LLVM_SYMBOLIZER)"

# test-fault-null, test-fault-write, test-fault-execute, test-fault-overflow: each boots a kernel
# built to take one fault the kernel's mappings make (a read near address zero, a write to code, a
# branch to data, a push below the boot stack) and expects its panic line, with the reason, the
# address and the syndrome check-fault.sh names, then the power-off.
test-fault-null:
	$(call fault-test,fault-null,$(FAULT_EXCEPTION_NAME))

test-fault-write:
	$(call fault-test,fault-write,$(FAULT_EXCEPTION_NAME))

test-fault-execute:
	$(call fault-test,fault-execute,$(PREFETCH_EXCEPTION_NAME))

test-fault-overflow:
	$(call fault-test,fault-overflow,$(FAULT_EXCEPTION_NAME))

# test-core-fault: boots a kernel built to read near address zero on the second core once it ticks,
# and expects that core's panic, from its own fault stack, with the core, address and syndrome
# check-fault.sh names, after the timer's interrupts on both cores, then the power-off from that core.
test-core-fault:
	@$(MAKE) --no-print-directory selftest-kernel-core-fault
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-core-fault/kernel.elf $(BUILD_DIR)/boot-test/core-fault
	sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(FAULT_EXCEPTION_NAME)' --interrupts $(TICK_INTERRUPTS) \
		$(BUILD_DIR)/boot-test/core-fault/qemu.log
	sh Tests/Boot/check-fault.sh core-fault $(BUILD_DIR)/boot-test/core-fault \
		$(BUILD_DIR)/selftest-core-fault/kernel.elf "$(LLVM_NM)" "$(LLVM_SYMBOLIZER)"

# test-thread-overflow: boots a kernel built to recurse without end on a thread's stack after the
# demonstrations. The guard follows the slots of the idle threads and the executor. Check the
# panic, the fault address and syndrome, and the power-off.
test-thread-overflow:
	@$(MAKE) --no-print-directory selftest-kernel-thread-overflow
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-thread-overflow/kernel.elf $(BUILD_DIR)/boot-test/thread-overflow
	sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(FAULT_EXCEPTION_NAME)' \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-thread-overflow/kernel.elf) \
		$(BUILD_DIR)/boot-test/thread-overflow/qemu.log
	sh Tests/Boot/check-fault.sh thread-overflow $(BUILD_DIR)/boot-test/thread-overflow \
		$(BUILD_DIR)/selftest-thread-overflow/kernel.elf "$(LLVM_NM)" "$(LLVM_SYMBOLIZER)" $(QEMU_CORES)

# test-domain-kernel-trap: boots a kernel built to fail a run-time check in the kernel code that
# writes a typed domain's line, on the domain's thread, and expects the panic of that trap, which the
# kernel must not contain, after the boxes and the timer's interrupts, then the power-off.
test-domain-kernel-trap:
	@$(MAKE) --no-print-directory selftest-kernel-domain-kernel-trap
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-domain-kernel-trap/kernel.elf $(BUILD_DIR)/boot-test/domain-kernel-trap
	sh $(EXCEPTION_LOG_CHECK) --expect 'fault:$(TRAP_EXCEPTION_NAME)' --interrupts $(TICK_INTERRUPTS) --boxes \
		$(call preemption-point,$(BUILD_DIR)/selftest-domain-kernel-trap/kernel.elf) \
		$(BUILD_DIR)/boot-test/domain-kernel-trap/qemu.log
	sh Tests/Boot/check-fault.sh domain-kernel-trap $(BUILD_DIR)/boot-test/domain-kernel-trap \
		$(BUILD_DIR)/selftest-domain-kernel-trap/kernel.elf "$(LLVM_NM)" "$(LLVM_SYMBOLIZER)"

# The stack-starvation self-test's lines (Tests/Guest/Boot/StarvationDemonstration.swift): each typed
# domain ends not started, for the reason the memory gives, which the machine's size decides: with
# QEMU's memory the page frames run out before the slots do. Then the kernel's check that every thread
# stack and capability came back.
STARVATION_THREADLESS_LINE := $(SYSTEM_NAME): domain threadless: not started:
STARVATION_STACKLESS_LINE := $(SYSTEM_NAME): domain stackless: not started:
STARVATION_UNWATCHED_LINE := $(SYSTEM_NAME): domain unwatched: not started:
STARVATION_SUMMARY_LINE := $(SYSTEM_NAME): domains without stacks: ended not started, and every thread stack and \
	capability came back

# test-stack-starvation: boots a kernel built to hold every thread stack it can make after the
# demonstrations, and to start typed domains then: one without a stack for its thread, one without a
# stack for its own code, one whose supervisor has none. Expects each to end not started, everything
# they were given back, and the power-off. A test of its own: the stacks it makes stay mapped, so it
# leaves the kernel no free page frames.
test-stack-starvation:
	@$(MAKE) --no-print-directory selftest-kernel-stack-starvation
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(STARVATION_THREADLESS_LINE)' --expect-line-start '$(STARVATION_STACKLESS_LINE)' \
		--expect-line-start '$(STARVATION_UNWATCHED_LINE)' --expect-line-start '$(STARVATION_SUMMARY_LINE)' \
		$(BUILD_DIR)/selftest-stack-starvation/kernel.elf $(BUILD_DIR)/boot-test/stack-starvation
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-stack-starvation/kernel.elf) \
		$(BUILD_DIR)/boot-test/stack-starvation/qemu.log
	@$(MAKE) --no-print-directory test-launch-slots

.PHONY: test-launch-slots
# test-launch-slots: give all 32,768 stacks their 512 MiB of backing plus room for the guest.
test-launch-slots:
	@$(MAKE) --no-print-directory selftest-kernel-stack-starvation
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--qemu-arg -m --qemu-arg 640M --qemu-arg -append --qemu-arg test=launch-slots \
		--expect-line-start '$(SYSTEM_NAME): launch: not started: every thread stack slot is in use' \
		--expect-line-start '$(SYSTEM_NAME): launch: exited with 0' \
		--expect-line-start '$(SYSTEM_NAME): boxes: full stack region refused a launch, one returned slot sufficed, peer ran' \
		$(BUILD_DIR)/selftest-stack-starvation/kernel.elf $(BUILD_DIR)/boot-test/launch-slots
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-stack-starvation/kernel.elf) \
		$(BUILD_DIR)/boot-test/launch-slots/qemu.log

# test-console-writers: checks that one drain of a full console channel wakes both waiting writers. Then
# that a box whose program the image does not carry is refused and keeps nothing, and that one it carries
# runs after it.
test-console-writers:
	@$(MAKE) --no-print-directory selftest-kernel-console-writers
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(CONSOLE_DRAIN_LINE)' --expect-line-start '$(CONSOLE_STOP_LINE)' \
		--expect-line-start '$(ABSENT_PROGRAM_LINE)' --expect-line-start '$(PRESENT_PROGRAM_LINE)' \
		$(BUILD_DIR)/selftest-console-writers/kernel.elf $(BUILD_DIR)/boot-test/console-writers
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-console-writers/kernel.elf) \
		$(BUILD_DIR)/boot-test/console-writers/qemu.log

# The host tests of the Swift programs' output and input, compiled from the runtime's own sources for macOS. Without
# -fno-builtin, the compiler may turn the test's own printf into a call of the runtime's putchar.
SWIFT_OUTPUT_TEST := $(BUILD_DIR)/swift-output-test
SWIFT_OUTPUT_TEST_OBJECT := $(BUILD_DIR)/swift-output-test.o
SWIFT_INPUT_TEST := $(BUILD_DIR)/swift-input-test
SWIFT_INPUT_TEST_OBJECT := $(BUILD_DIR)/swift-input-test.o
SWIFT_RUNTIME_TEST_C_FLAGS = -isysroot $(MACOS_SDK) -std=c11 -fno-builtin -O1 -g -fsanitize=address,undefined \
	-Wall -Wextra -Werror -I Runtime/Swift

# The same compiler and checks as in the guest, with macOS for a target. Each test adds its module.
SWIFT_RUNTIME_TEST_FLAGS = -target arm64-apple-macos26 -sdk $(MACOS_SDK) -enable-experimental-feature Embedded -wmo \
	-parse-as-library -swift-version 6 -Osize -g -strict-memory-safety -Werror StrictMemorySafety \
	-Xfrontend -disable-stack-protector

# The line `version` prints, read from the source it is compiled with.
SWIFT_VERSION_BANNER = $(SYSTEM_NAME) $(shell sed -n 's/^ *public static let version: StaticString = "\(.*\)"$$/\1/p' Kernel/someOS/SystemIdentity.swift)

# The numbers of that version, without its suffix: what `ProcessInfo.operatingSystemVersion` holds. Read
# apart from the programs' own reading, so that one cannot vouch for the other.
# Each component keeps at least one digit when leading zeros are stripped.
SWIFT_VERSION_NUMBERS = $(shell sed -En 's/^ *public static let version: StaticString = "0*([0-9]+)\.0*([0-9]+)\.0*([0-9]+).*"$$/\1.\2.\3/p' Kernel/someOS/SystemIdentity.swift)

# test-swift-apps: checks what Swift programs print. First the runtime's output on the host: each request's
# length, and every kind of failure, and its input: how reads become lines. Then the programs' linked images, and which of them may allocate.
# Then a boot that runs them in boxes with a console, without one, stopped while they wait for room, out
# of memory and after a wrong `free`, twice, comparing every byte.
test-swift-apps:
	@mkdir -p $(BUILD_DIR)
	$(SWIFTC) $(SWIFT_RUNTIME_TEST_FLAGS) -module-name ApplicationOutput -import-objc-header $(SWIFT_OUTPUT_HEADER) \
		-c -o $(SWIFT_OUTPUT_TEST_OBJECT) $(SWIFT_OUTPUT_SOURCES)
	$(CLANG) $(SWIFT_RUNTIME_TEST_C_FLAGS) -o $(SWIFT_OUTPUT_TEST) Tests/Programs/swift-output-test.c $(SWIFT_OUTPUT_TEST_OBJECT)
	$(SWIFT_OUTPUT_TEST) '$(SWIFT_VERSION_BANNER)'
	$(SWIFTC) $(SWIFT_RUNTIME_TEST_FLAGS) -module-name ApplicationInput -import-objc-header $(SWIFT_INPUT_HEADER) \
		-c -o $(SWIFT_INPUT_TEST_OBJECT) $(SWIFT_INPUT_SOURCES)
	$(CLANG) $(SWIFT_RUNTIME_TEST_C_FLAGS) -o $(SWIFT_INPUT_TEST) Tests/Programs/swift-input-test.c $(SWIFT_INPUT_TEST_OBJECT)
	$(SWIFT_INPUT_TEST)
	@$(MAKE) --no-print-directory selftest-kernel-swift-apps
	python3 -I $(BUNDLE_CHECK) swift-apps $(BUILD_DIR)/selftest-swift-apps
	python3 -I Tests/Programs/check-swift-programs.py \
		$(patsubst %,$(BUILD_DIR)/selftest-swift-apps/programs/%.elf,$(SWIFT_APPS_SWIFT_PROGRAMS))
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(call swift-apps-round-arguments,1) $(call swift-apps-round-arguments,2) $(swift-words-arguments) \
		$(swift-input-arguments) $(swift-pipe-arguments) $(swift-staged-arguments) \
		--expect-line-start '$(SWIFT_APPS_END_LINE)' \
		$(BUILD_DIR)/selftest-swift-apps/kernel.elf $(BUILD_DIR)/boot-test/swift-apps
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-swift-apps/kernel.elf) \
		$(BUILD_DIR)/boot-test/swift-apps/qemu.log

# test-domain-stops: ends typed domains at each of their kernel entries and waits in turn, by a stop or a
# fault, and checks after each that everything came back. The kernel counts the faults, as the exception log must hold
# exactly as many: how many entries there are varies from boot to boot.
test-domain-stops:
	@$(MAKE) --no-print-directory selftest-kernel-domain-stops
	sh $(BOOT_TEST) --expect pass --timeout $(STOPS_TIMEOUT_SECONDS) \
		--expect-line-start '$(STOPS_FILLER_LINE)' --expect-line-start '$(STOPS_FILLER_WAIT_LINE)' \
		--expect-line-start '$(STOPS_CHECKER_LINE)' --expect-line-start '$(STOPS_CHECKER_WAIT_LINE)' \
		--expect-line-start '$(STOPS_PING_LINE)' --expect-line-start '$(STOPS_PING_WAIT_LINE)' \
		--expect-line-start '$(STOPS_PONG_LINE)' --expect-line-start '$(STOPS_PONG_WAIT_LINE)' \
		--expect-line-start '$(STOPS_SLEEPER_LINE)' --expect-line-start '$(STOPS_SLEEPER_WAIT_LINE)' \
		--expect-line-start '$(STOPS_ENTROPY_LINE)' --expect-line-start '$(STOPS_ENTROPY_WAIT_LINE)' \
		--expect-line-start '$(STOPS_RESTART_LINE)' --expect-line-start '$(STOPS_ASKED_LINE)' \
		--expect-line-start '$(STOPS_ASKED_WAIT_LINE)' --expect-line-start '$(STOPS_CONSOLE_LINE)' \
		$(BUILD_DIR)/selftest-domain-stops/kernel.elf $(BUILD_DIR)/boot-test/domain-stops
	sh $(EXCEPTION_LOG_CHECK) --expect power-off --interrupts $(TICK_INTERRUPTS) \
		--domain-faults "$$(sed -n 's/^$(STOPS_FAULTS_LINE) //p' $(BUILD_DIR)/boot-test/domain-stops/serial.log)" \
		$(call preemption-point,$(BUILD_DIR)/selftest-domain-stops/kernel.elf) \
		$(BUILD_DIR)/boot-test/domain-stops/qemu.log

.PHONY: test-wake-latency
# test-wake-latency: measure task wake delay on one and two cores. WAKE_SERIES=full repeats each boot three times.
test-wake-latency:
	python3 -I Tests/Boot/wake-latency-test.py
	@$(MAKE) --no-print-directory selftest-kernel-wake-latency
	python3 -I $(BUNDLE_CHECK) empty $(BUILD_DIR)/selftest-wake-latency
	python3 -I Tests/Boot/wake-latency.py $(BUILD_DIR)/selftest-wake-latency/kernel.elf \
		$(BUILD_DIR)/boot-test/wake-latency $(BOOT_TIMEOUT_SECONDS) $(TICK_INTERRUPTS) \
		$(SYSTEM_NAME) $(or $(WAKE_SERIES),sample) \
		$(call preemption-point,$(BUILD_DIR)/selftest-wake-latency/kernel.elf)

# test-task-switch: boots a kernel built to call `Scheduler.yield()` from a task after the
# demonstrations, and expects the scheduler's panic for a task that switches its thread, raised in
# Scheduler.swift before anything changed, then the power-off.
test-task-switch:
	@$(MAKE) --no-print-directory selftest-kernel-task-switch
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --expect-reason '$(TASK_SWITCH_PANIC_REASON)' \
		--expect-line-start '$(TASK_SWITCH_PANIC_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-task-switch/kernel.elf $(BUILD_DIR)/boot-test/task-switch
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-task-switch/kernel.elf) \
		$(BUILD_DIR)/boot-test/task-switch/qemu.log

# test-heap-retention: sample reuse and page pressure. HEAP_SERIES=full repeats the complete matrix.
test-heap-retention:
	@$(MAKE) --no-print-directory selftest-kernel-heap-retention
	python3 -I $(BUNDLE_CHECK) empty $(BUILD_DIR)/selftest-heap-retention
	python3 -I Tests/Boot/heap-retention.py $(BUILD_DIR)/selftest-heap-retention/kernel.elf \
		$(BUILD_DIR)/boot-test/heap-retention $(BOOT_TIMEOUT_SECONDS) $(TICK_INTERRUPTS) \
		$(BOOT_RAM_START) $(SYSTEM_NAME) $(or $(HEAP_SERIES),sample)

# test-memory: boots the normal kernel on a machine with more RAM, and expects the pass marker and
# the memory line of that machine: the kernel reads its memory from the device tree. It takes the
# timer's interrupts as the normal boot does.
test-memory: $(KERNEL)
	sh $(BOOT_TEST) --expect pass --expect-line-start '$(LARGER_MEMORY_LINE)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(call page-line,$(KERNEL),$(BOOT_RAM_START),$(LARGER_RAM_END))' \
		--qemu-arg -m --qemu-arg $(LARGER_MEMORY) $(KERNEL) $(BUILD_DIR)/boot-test/memory
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(call demonstrations-log-flags,$(KERNEL)) \
		$(BUILD_DIR)/boot-test/memory/qemu.log

# test-second-owner: boots a kernel built to claim its console a second time, and expects the
# inventory's refusal as a panic, then the power-off.
test-second-owner:
	@$(MAKE) --no-print-directory selftest-kernel-second-owner
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --expect-reason '$(SECOND_OWNER_PANIC_REASON)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-second-owner/kernel.elf $(BUILD_DIR)/boot-test/second-owner
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(BUILD_DIR)/boot-test/second-owner/qemu.log

# test-other-controller: boots the normal kernel on a machine with a GICv3, and expects the memory
# line, then the inventory's refusal of the interrupt controller as a panic, then the power-off: the
# kernel drives only the controller the device tree describes, and refuses one it has no driver for.
test-other-controller: $(KERNEL)
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --expect-reason '$(OTHER_CONTROLLER_PANIC_REASON)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(BOOT_MEMORY_LINE)' --qemu-arg -machine --qemu-arg $(OTHER_CONTROLLER) \
		$(KERNEL) $(BUILD_DIR)/boot-test/other-controller
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(BUILD_DIR)/boot-test/other-controller/qemu.log

# test-image-extent: relink the direct and EFI kernels across a level 3 table boundary.
.PHONY: test-image-extent image-extent-fixtures image-extent-direct
test-image-extent:
	@$(MAKE) --no-print-directory image-extent-fixtures PROFILE=direct
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" uefi-files
	@$(MAKE) --no-print-directory image-extent-fixtures PROFILE=efi \
		BUILD_DIR=build/efi-kernel VARIANT_DEFINES=-DEFI_KERNEL PROGRAM_PROFILE=product

image-extent-fixtures: $(KERNEL)
	python3 -I Tests/UEFI/image-extent.py $(PROFILE) "$(MAKE)" $(KERNEL) $(LLVM_NM) $(LINKER_SCRIPT) \
		$(LINKER) $(filter-out -T $(LINKER_SCRIPT) -Map=%,$(LINKER_FLAGS)) \
		$(ASSEMBLY_OBJECTS) $(CORE_OBJECT) $(CONCURRENCY_LIBRARY)

# Use the storage profile and null disk for a short boot with full translation and frame audits.
image-extent-direct:
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) $(call unfit-line-arguments,null) \
		--expect-line-start '$(call translation-line,$(EXTENT_ELF))' \
		--expect-line-start '$(call page-line,$(EXTENT_ELF),$(BOOT_RAM_START),$(BOOT_RAM_END))' \
		$(EXTENT_ELF) $(EXTENT_LOG)
	$(call storage-profile-log,$(EXTENT_ELF),$(EXTENT_LOG))

# test-boot-stub-exclusives: disassembles the normal kernel and fails on any exclusive access or
# atomic memory instruction ($(EXCLUSIVE_MNEMONICS)) inside $(BOOT_STUB_SYMBOLS), the only code that
# runs with translation off, printing the instruction's line. It also fails when the rest of the image holds
# none: the kernel's atomics compile to them, so finding none means the pattern no longer matches.
# Nothing is booted.
test-boot-stub-exclusives: $(KERNEL) | check-tools
	@$(LLVM_OBJDUMP) -d --no-show-raw-insn $(KERNEL) > $(BUILD_DIR)/kernel.disassembly
	@if ! awk -F '\t' -v pattern='$(EXCLUSIVE_MNEMONICS)' -v stubs=' $(BOOT_STUB_SYMBOLS) ' ' \
		/^[0-9a-f]+ <.*>:$$/ { function_name = $$0; sub(/^[0-9a-f]+ </, "", function_name); sub(/>:$$/, "", function_name) } \
		/^ *[0-9a-f]+:/ && $$2 ~ pattern { \
			if (index(stubs, " " function_name " ")) { print "EXCLUSIVE ACCESS: in " function_name ": " $$0; found = 1 } \
			else elsewhere++ \
		} \
		END { if (!elsewhere) print "EXCLUSIVE ACCESS: none in the whole image; the pattern matches nothing"; exit found || !elsewhere } \
		' $(BUILD_DIR)/kernel.disassembly; then \
		echo "BOOT STUB EXCLUSIVES: failed; an exclusive access with translation off is not guaranteed to work"; \
		exit 1; \
	fi
	@echo "BOOT STUB EXCLUSIVES: none in $(BOOT_STUB_SYMBOLS), which run with translation off; the rest of the image has some"

# test-early-allocation: boots a kernel built to allocate before the heap exists, and expects the
# heap's panic, then the power-off.
test-early-allocation:
	@$(MAKE) --no-print-directory selftest-kernel-early-allocation
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --expect-reason '$(EARLY_ALLOCATION_PANIC_REASON)' --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-early-allocation/kernel.elf $(BUILD_DIR)/boot-test/early-allocation
	sh $(EXCEPTION_LOG_CHECK) --expect power-off $(BUILD_DIR)/boot-test/early-allocation/qemu.log

# test-interrupt-allocation: boots a kernel whose interrupt handler allocates, and expects the
# heap's panic in the first interrupt, which never returns, then the power-off.
test-interrupt-allocation:
	@$(MAKE) --no-print-directory selftest-kernel-interrupt-allocation
	sh $(BOOT_TEST) --expect panic --reject-line-start '$(CORES_NOT_STOPPED_LINE)' --expect-reason '$(INTERRUPT_ALLOCATION_PANIC_REASON)' \
		--timeout $(BOOT_TIMEOUT_SECONDS) \
		$(BUILD_DIR)/selftest-interrupt-allocation/kernel.elf $(BUILD_DIR)/boot-test/interrupt-allocation
	sh $(EXCEPTION_LOG_CHECK) --expect fault:$(IRQ_EXCEPTION_NAME) $(BUILD_DIR)/boot-test/interrupt-allocation/qemu.log

# test-exception-migration: moves an allocating domain between cores after it samples a peer's IRQ.
test-exception-migration:
	@$(MAKE) --no-print-directory selftest-kernel-exception-migration
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(EXCEPTION_MIGRATION_LINE)' \
		$(BUILD_DIR)/selftest-exception-migration/kernel.elf $(BUILD_DIR)/boot-test/exception-migration
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-exception-migration/kernel.elf) \
		$(BUILD_DIR)/boot-test/exception-migration/qemu.log

# test-exception-paths: walks the normal kernel's call graph from the vector table's two routines,
# and fails, naming the chain, if it reaches the heap's hooks, the scheduler or a call through a
# register.
# Nothing is booted.
test-exception-paths: $(KERNEL) | check-tools
	sh $(EXCEPTION_PATHS_CHECK) $(KERNEL) $(LLVM_OBJDUMP) $(SWIFT_DEMANGLE) $(BUILD_DIR)/exception-paths

# test-hosted-seam: checks invariant 15, that everything above `Arch` builds for the hosted application: builds Support,
# Platform, Drivers, someOS, the protocols, the domains each kernel builds (mk/modules.mk) and Core for macOS, as
# Embedded Swift with the kernel's flags, against the stub Arch in Kernel/Arch/host-stub, which declares the machine's
# interface and runs nothing. Objects only: nothing is linked or run. The SDK is the one `xcrun` names.
test-hosted-seam: | check-tools
	sh $(HOSTED_SEAM_CHECK) $(SWIFTC) "$$(xcrun --show-sdk-path)" $(BUILD_DIR)/hosted-seam \
		'$(SWIFT_LIBRARIES)' '$(PROTOCOLS)' '$(DIRECT_CORE_SOURCES)' '$(EFI_CORE_SOURCES)' \
		$(foreach domain,$(KERNEL_DOMAINS),$(DOMAIN_FOLDER_$(domain)))

# Which of the build-system test's checks run: all when empty, or `inventory` or `composition`.
CHECKS :=

# test-build-system: checks the build's own rules in a scratch copy of the tree: the program inventory's
# refusals, rebuilds after a deleted source or a changed flag, nothing to do when nothing changed, and
# `clean`'s refusals. Not part of `test`: it builds the kernel several times. `CHECKS=inventory` runs only
# the inventory's checks. `CHECKS=composition` switches between direct and EFI builds in one folder.
test-build-system:
	sh $(BUILD_SYSTEM_TEST) $(CHECKS)

# What test-breakages reads and runs, and the breakages it tries: all when empty.
BREAKAGES_DIR := Tests/Breakages
BREAKAGES_TOOL := Tools/check-breakages.py
ONLY :=

# test-breakages: breaks a copy of the tree in one place at a time, as each file of $(BREAKAGES_DIR) says, and
# requires that the test it names fails, and for that reason. `ONLY=<name>` tries one, or several in quotes. Not
# part of `test`: it looks at the tests, not at the code, and takes minutes.
test-breakages: check-tools
	python3 -I $(BREAKAGES_TOOL) $(BREAKAGES_DIR) $(BUILD_DIR)/breakages $(ONLY)

# concurrency: builds the embedded concurrency runtime, which every kernel build does first.
concurrency: $(CONCURRENCY_LIBRARY)

# picolibc: builds the C library the programs on the `picolibc` runtime link; every kernel build does.
picolibc: $(PICOLIBC_LIBRARY)

# MARK: - Build steps

# check-tools: fails with a clear message when a tool the build needs is missing.
check-tools:
	@for tool in "$(SWIFTC)" "$(SWIFT)" "$(SWIFT_FORMAT)" "$(CLANG)" "$(LINKER)" "$(LLVM_NM)" "$(LLVM_SYMBOLIZER)" "$(LLVM_OBJDUMP)" \
		"$(SWIFT_DEMANGLE)"; do \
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

# FORCE: check each record even when all files have the same timestamp.
FORCE:

# Emit the four libraries, each with its own search path.
$(SUPPORT_MODULE): $(SUPPORT_SOURCES) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) $(SUPPORT_SEARCH_PATHS) -module-name Support \
		-emit-module -emit-module-path $@ $(SUPPORT_SOURCES)

$(PLATFORM_MODULE): $(PLATFORM_SOURCES) $(SUPPORT_MODULE) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) $(PLATFORM_SEARCH_PATHS) -module-name Platform \
		-emit-module -emit-module-path $@ $(PLATFORM_SOURCES)

$(ARCH_MODULE): $(ARCH_SOURCES) $(ARCH_HEADERS) $(SUPPORT_MODULE) $(PLATFORM_MODULE) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) $(ARCH_SEARCH_PATHS) -module-name Arch \
		-emit-module -emit-module-path $@ $(ARCH_SOURCES)

$(DRIVERS_MODULE): $(DRIVERS_SOURCES) $(SUPPORT_MODULE) $(PLATFORM_MODULE) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) $(DRIVERS_SEARCH_PATHS) -module-name Drivers \
		-emit-module -emit-module-path $@ $(DRIVERS_SOURCES)

$(SOMEOS_MODULE): $(SOMEOS_SOURCES) $(CONCURRENCY_MODULE) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) $(SOMEOS_SEARCH_PATHS) $(KERNEL_PACKAGE_FLAGS) -module-name someOS \
		-emit-module -emit-module-path $@ $(SOMEOS_SOURCES)

# The sources of library $(1), in its directory and the ones in it.
swift-library-sources = $(sort $(wildcard Libraries/$(1)/*.swift Libraries/$(1)/*/*.swift))

# Each library: its sources must pass the domain rules, importing the concurrency runtime alone, then
# compile without the kernel's package name.
define swift-library-rule
$(SWIFT_LIBRARY_MODULE_DIR)/$(1).swiftmodule: $(call swift-library-sources,$(1)) $(DOMAIN_CHECK) \
		$(CONCURRENCY_LIBRARY) $(CONCURRENCY_MODULE) Makefile mk/modules.mk FORCE | check-tools
	@$$(BUILD_STEP) sh $(DOMAIN_CHECK) --imports '_Concurrency' $(SWIFTC) $(call swift-library-sources,$(1)) -- \
		$(SWIFTC) $(SWIFT_FLAGS) $(SWIFT_LIBRARY_SEARCH_PATHS) -module-name $(1) -emit-module -emit-module-path $$@ \
		$(call swift-library-sources,$(1))
endef
$(foreach library,$(SWIFT_LIBRARIES),$(eval $(call swift-library-rule,$(library))))

# Each protocol: its sources must pass the domain rules, importing someOS and the libraries alone,
# then compile in the kernel's package, so that its messages may carry capabilities.
define protocol-rule
$(PROTOCOL_MODULE_DIR)/$(1).swiftmodule: $(sort $(wildcard Protocols/$(1)/*.swift)) $(SOMEOS_MODULE) \
		$(SWIFT_LIBRARY_MODULES) $(DOMAIN_CHECK) $(CONCURRENCY_MODULE) Makefile mk/modules.mk FORCE | check-tools
	@$$(BUILD_STEP) sh $(DOMAIN_CHECK) --imports '$(SWIFT_LIBRARIES)' $(SWIFTC) $(sort $(wildcard Protocols/$(1)/*.swift)) -- \
		$(SWIFTC) $(SWIFT_FLAGS) $(PROTOCOL_SEARCH_PATHS) $(KERNEL_PACKAGE_FLAGS) -module-name $(1) \
		-emit-module -emit-module-path $$@ $(sort $(wildcard Protocols/$(1)/*.swift))
endef
$(foreach protocol,$(PROTOCOLS),$(eval $(call protocol-rule,$(protocol))))

# Keep the font outside the kernel sources and compile the console glyphs and text logo.
CONSOLE_BITMAP := $(BUILD_DIR)/generated/ConsoleBitmap.swift
CONSOLE_STRIKES := $(foreach height,16 20 24 32,Fonts/Terminus/ter-u$(height)n.bdf.gz)
$(CONSOLE_BITMAP): Tools/console-font.py Fonts/SwiftBird.txt $(CONSOLE_STRIKES) FORCE
	@$(BUILD_STEP) python3 -I Tools/console-font.py $@

# The web server's files: the pages of Site/ and the Swift bird as a PNG.
SITE_CONTENT := $(BUILD_DIR)/generated/SiteContent.swift
$(SITE_CONTENT): Tools/site-content.py Site/index.html Site/site.css Fonts/SwiftBird.txt \
		Kernel/someOS/SystemIdentity.swift FORCE
	@$(BUILD_STEP) python3 -I Tools/site-content.py $@

# Each domain: its sources must pass the domain rules, importing someOS, the protocols and the
# libraries alone, then compile without the kernel's package name. One step does both, so a refused source never
# leaves a module behind.
define domain-rule
$(DOMAIN_MODULE_FOLDER_$(1))/$(1).swiftmodule: $(call domain-sources,$(1)) $(SOMEOS_MODULE) $(PROTOCOL_MODULES) \
		$(SWIFT_LIBRARY_MODULES) $(DOMAIN_CHECK) $(CONCURRENCY_MODULE) Makefile mk/modules.mk FORCE | check-tools
	@$$(BUILD_STEP) sh $(DOMAIN_CHECK) --imports '$(SWIFT_LIBRARIES) $(PROTOCOLS)' $(SWIFTC) $(call domain-sources,$(1)) -- \
		$(SWIFTC) $(SWIFT_FLAGS) $(DOMAIN_SEARCH_PATHS) -module-name $(1) -emit-module -emit-module-path $$@ \
		$(call domain-sources,$(1))
endef
$(foreach domain,$(KERNEL_DOMAINS),$(eval $(call domain-rule,$(domain))))

# Embedded Swift generates the code of every imported module here, the domains' included.
$(CORE_OBJECT): $(CORE_SOURCES) $(LIBRARY_MODULES) $(SWIFT_LIBRARY_MODULES) $(PROTOCOL_MODULES) $(DOMAIN_MODULES) $(CONCURRENCY_LIBRARY) $(CONCURRENCY_MODULE) \
		Makefile mk/modules.mk FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) $(KERNEL_PACKAGE_FLAGS) -module-name Core -c -o $@ \
		$(CORE_SOURCES)

# One object per assembly file, in a tree that mirrors the sources.
$(BUILD_DIR)/objects/%.o: %.S $(ASSEMBLY_HEADERS) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(ASSEMBLY_FLAGS) -c -o $@ $<

# The kernel image.
$(KERNEL): $(ASSEMBLY_OBJECTS) $(CORE_OBJECT) $(CONCURRENCY_LIBRARY) $(LINKER_SCRIPT) $(MEMORY_MAP_SCRIPT) Makefile FORCE
	@$(BUILD_STEP) $(LINKER) $(LINKER_FLAGS) -o $@ $(ASSEMBLY_OBJECTS) $(CORE_OBJECT) $(CONCURRENCY_LIBRARY)

# The concurrency runtime: one step, recorded beside the library as every build step is, rerun
# when the archive, the script, the toolchain or the SDK changes, and when the library or the module
# is missing (CONCURRENCY_STEP_MODE). The module is written beside the library by the same run, so
# its own rule makes nothing. The archive is required on every build; it is a prerequisite only
# once it exists, because a rule for it would be run by `make -B` and nothing can make it but a
# download.
$(CONCURRENCY_LIBRARY): $(wildcard $(SWIFT_SOURCE_ARCHIVE)) $(CONCURRENCY_SCRIPT) FORCE | check-tools
	@if [ ! -f $(SWIFT_SOURCE_ARCHIVE) ]; then \
		echo "error: $(SWIFT_SOURCE_ARCHIVE) is missing; download it from $(SWIFT_SOURCE_URL) (37 MB)" >&2; \
		exit 1; \
	fi
	@bash Tools/build-step.sh "$@" $(CONCURRENCY_STEP_MODE) $(filter-out FORCE,$^) -- \
		bash $(CONCURRENCY_SCRIPT) $(SWIFT_SOURCE_ARCHIVE) $(SWIFT_SOURCE_DIR) $(TOOLCHAIN_BIN) "$(MACOS_SDK)" \
		$(CONCURRENCY_DIR)

$(CONCURRENCY_MODULE): $(CONCURRENCY_LIBRARY) ;
