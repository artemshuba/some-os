# Builds the someOS kernel, boots it in QEMU, and runs its tests and lint.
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
CORE_SOURCES := $(shell find Kernel/Core -name '*.swift' 2>/dev/null | sort)
ASSEMBLY_SOURCES := $(shell find Kernel/Arch/aarch64 -name '*.S' 2>/dev/null | sort)
ARCH_HEADERS := $(ARCH_INCLUDE_DIR)/ArchAssembly.h $(ARCH_INCLUDE_DIR)/BoxFrame.h $(ARCH_INCLUDE_DIR)/module.modulemap
ASSEMBLY_HEADERS := $(ARCH_INCLUDE_DIR)/CPUState.h $(ARCH_INCLUDE_DIR)/BoxFrame.h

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

# The programs boxes run, built apart from the kernel and carried in its image (the bundle), in the
# order of `BundledProgram`'s cases, which a host test compares (BundleListTests). Each is one ELF
# executable from one source: Programs/<name>.S; Programs/<name>.c, linked with Programs/runtime/;
# Programs/swift/<name>.swift, linked with the Swift programs' own runtime (Programs/swift/runtime/);
# or Programs/standard/<name>.c, linked with the C library and its port (Programs/libc/). The
# bundle's table is made from this list too, so a name has its row and its image or the build fails.
BUNDLED_PROGRAMS := first intruder hijacker stackrunner undefined sandbox spinner twin hello grower \
	writablecode recycler primes fpstate heapedge flooder version printer longline \
	statistics objects copies exhaustion doublefree identity
PROGRAM_DIR := $(BUILD_DIR)/programs
PROGRAM_LINKER_SCRIPT := Programs/box.ld
PROGRAM_INCLUDE_DIR := Programs/include
PROGRAM_HEADERS := $(PROGRAM_INCLUDE_DIR)/Trap.h
PROGRAM_RUNTIME_SOURCES := $(sort $(wildcard Programs/runtime/*.c))
PROGRAM_RUNTIME_OBJECTS := $(patsubst Programs/%.c,$(PROGRAM_DIR)/%.o,$(PROGRAM_RUNTIME_SOURCES))

# The source of bundled program $(1), or nothing when it has none.
program-source = $(firstword $(wildcard Programs/$(1).S Programs/$(1).c Programs/standard/$(1).c Programs/swift/$(1).swift))

# The images of the bundled programs whose source matches the pattern $(1).
program-images = $(foreach program,$(BUNDLED_PROGRAMS),$(if $(filter $(1),$(call program-source,$(program))),$(PROGRAM_DIR)/$(program).elf))

SWIFT_PROGRAM_IMAGES := $(call program-images,Programs/swift/%.swift)
SWIFT_PROGRAM_OBJECTS := $(SWIFT_PROGRAM_IMAGES:.elf=.o)

# What every Swift program is linked with: its start, its output and its heap, from
# Programs/swift/runtime/, and the kernel's own `memset`, `memcpy` and `memmove`, which the compiler
# calls (`print` of an integer moves its digits).
SWIFT_RUNTIME_SOURCES := $(sort $(wildcard Programs/swift/runtime/*.c))
SWIFT_RUNTIME_HEADERS := $(sort $(wildcard Programs/swift/runtime/*.h))
SWIFT_RUNTIME_OBJECTS := $(patsubst Programs/%.c,$(PROGRAM_DIR)/%.o,$(SWIFT_RUNTIME_SOURCES))

# The heap is Swift, one module of the program's allocation hooks and the blocks they share with the
# kernel's heap. A program that allocates nothing is linked without it.
SWIFT_HEAP_SOURCES := Programs/swift/runtime/heap.swift Kernel/Support/Box/BoxHeap.swift \
	Kernel/Support/Box/BoxHeapRefusal.swift Kernel/Support/Memory/BlockHeap.swift \
	Kernel/Support/Memory/HeapMisuse.swift Kernel/Support/Memory/PageGeometry.swift
SWIFT_HEAP_HEADER := Programs/swift/runtime/heap.h

# The Swift sources compiled into every Swift program with its own: the system's identity, what
# `ProcessInfo` makes of it, and the other Swift files of the runtime, which are not the heap's. What a
# program does not use is left out of its image.
SWIFT_PROGRAM_SUPPORT := Kernel/someOS/SystemIdentity.swift $(sort $(wildcard Kernel/Support/Identity/*.swift)) \
	$(filter-out $(SWIFT_HEAP_SOURCES),$(sort $(wildcard Programs/swift/runtime/*.swift)))
SWIFT_HEAP_OBJECT := $(PROGRAM_DIR)/swift/runtime/heap.o
SWIFT_PROGRAM_LIBRARY := $(SWIFT_RUNTIME_OBJECTS) $(SWIFT_HEAP_OBJECT) \
	$(BUILD_DIR)/objects/Kernel/Arch/aarch64/Runtime/CompilerRuntime.o
ASSEMBLY_PROGRAM_IMAGES := $(call program-images,Programs/%.S)
STANDARD_PROGRAM_IMAGES := $(call program-images,Programs/standard/%.c)
C_PROGRAM_IMAGES := $(filter-out $(STANDARD_PROGRAM_IMAGES),$(call program-images,Programs/%.c))
STANDARD_PROGRAM_OBJECTS := $(patsubst $(PROGRAM_DIR)/%.elf,$(PROGRAM_DIR)/standard/%.o,$(STANDARD_PROGRAM_IMAGES))
SOURCELESS_PROGRAM_IMAGES := $(foreach program,$(BUNDLED_PROGRAMS),$(if $(call program-source,$(program)),,$(PROGRAM_DIR)/$(program).elf))

# The bundle's list, made from BUNDLED_PROGRAMS: `BUNDLED_PROGRAMS(row)` expands to `row(name,
# "bundled/name.elf")` for each program, in order, which `Box/bundle.S` uses for its labels and its table.
BUNDLE_LIST := $(PROGRAM_DIR)/bundled-programs.h
BUNDLE_LIST_TEXT := \#define BUNDLED_PROGRAMS(row) $(foreach program,$(BUNDLED_PROGRAMS),row($(program), "bundled/$(program).elf"))
LIBC_PORT_DIR := Programs/libc
LIBC_PORT_SOURCES := $(sort $(wildcard $(LIBC_PORT_DIR)/*.c))
LIBC_PORT_HEADERS := $(sort $(wildcard $(LIBC_PORT_DIR)/*.h))
LIBC_PORT_OBJECTS := $(patsubst $(LIBC_PORT_DIR)/%.c,$(PROGRAM_DIR)/libc/%.o,$(LIBC_PORT_SOURCES))
PROGRAM_IMAGES := $(patsubst %,$(PROGRAM_DIR)/%.elf,$(BUNDLED_PROGRAMS))

# The programs as the kernel carries them: the same segments without symbols and debug information,
# which the loader never reads and the kernel's 2 MiB slot has no room for.
BUNDLED_IMAGES := $(patsubst %,$(PROGRAM_DIR)/bundled/%.elf,$(BUNDLED_PROGRAMS))
PROGRAM_OBJECTS := $(patsubst %.elf,%.o,$(ASSEMBLY_PROGRAM_IMAGES) $(C_PROGRAM_IMAGES)) $(PROGRAM_RUNTIME_OBJECTS) \
	$(SWIFT_PROGRAM_OBJECTS) $(SWIFT_RUNTIME_OBJECTS) $(SWIFT_HEAP_OBJECT) $(STANDARD_PROGRAM_OBJECTS) $(LIBC_PORT_OBJECTS)

# picolibc, the C library: `Tools/build-picolibc.sh` builds it from its source archive into
# PICOLIBC_DIR, once for every kernel variant, as the concurrency runtime is built. The archive is
# downloaded by hand, once, from PICOLIBC_URL (3.2 MB), into artifacts/downloads/.
PICOLIBC_ARCHIVE := artifacts/downloads/picolibc-1.8.12.tar.xz
PICOLIBC_URL := https://github.com/picolibc/picolibc/releases/download/1.8.12/picolibc-1.8.12.tar.xz
PICOLIBC_SOURCE_DIR := build/picolibc-source
PICOLIBC_SCRIPT := Tools/build-picolibc.sh
PICOLIBC_DIR := build/picolibc
PICOLIBC_LIBRARY := $(PICOLIBC_DIR)/libc.a
PICOLIBC_INCLUDE_DIR := $(PICOLIBC_DIR)/install/include
PICOLIBC_HEADER_DIGESTS := $(PICOLIBC_DIR)/headers.sha256

# How a C program is compiled: for the kernel's target, freestanding, with no position-independent
# code (it runs where it is linked), no stack protector (no runtime to report it), and every warning
# an error.
PROGRAM_C_FLAGS := -target $(TARGET) -std=c11 -ffreestanding -fno-pic -fno-stack-protector -O2 -g \
	-Wall -Wextra -Werror -I $(PROGRAM_INCLUDE_DIR)

# How a program is linked: at its addresses, with nothing but its own objects, each segment's file
# bytes on a 4 KiB boundary of the file rather than the 64 KiB ld.lld assumes for AArch64, and no
# read-only-after-relocation part (RELRO): a static program has no relocations left to apply, and
# that part would be a segment of its own that does not start on a page.
PROGRAM_LINK_FLAGS := -static -nostdlib -z max-page-size=4096 -z norelro -T $(PROGRAM_LINKER_SCRIPT)

# How a program on the C library and the library's port are compiled: as other C programs, but not
# freestanding, since they have a standard library: picolibc's headers, never the host's.
STANDARD_C_FLAGS := -target $(TARGET) -std=c11 -nostdlibinc -isystem $(PICOLIBC_INCLUDE_DIR) -fno-pic \
	-fno-stack-protector -O2 -g -Wall -Wextra -Werror -I $(PROGRAM_INCLUDE_DIR) -I $(LIBC_PORT_DIR)
BUNDLE_OBJECT := $(BUILD_DIR)/objects/Kernel/Arch/aarch64/Box/bundle.o

# The Drivers module is compiled only when it has sources; swiftc refuses an empty module.
LIBRARY_MODULES := $(SUPPORT_MODULE) $(PLATFORM_MODULE) $(ARCH_MODULE) $(if $(DRIVERS_SOURCES),$(DRIVERS_MODULE)) \
	$(SOMEOS_MODULE)

# The libraries: Swift modules in Libraries/<Name>/, pure logic that a service and its clients share,
# such as a format on the disk. Each is built by the domain rules and sees only the concurrency
# runtime: it holds no capability and knows nothing of the kernel. Protocols and domains may import it.
SWIFT_LIBRARIES := Ethernet IPv4 StoreFormat StoreTrace KeyboardLayout RasterText SomeGraphics
SWIFT_LIBRARY_MODULE_DIR := $(BUILD_DIR)/modules/Libraries
SWIFT_LIBRARY_MODULES := $(patsubst %,$(SWIFT_LIBRARY_MODULE_DIR)/%.swiftmodule,$(SWIFT_LIBRARIES))

# The typed domains: Swift modules in Domains/<Name>/, each built by the domain rules and imported by
# Core, which starts them. A domain's module file goes into a directory every domain shares, which
# only Core sees: a domain's own search path holds someOS, the protocols, the libraries and the
# concurrency runtime, nothing else.
DOMAINS := NetworkDevice NetworkProbe NetworkService Greeter Ping Pong Faulter Watcher Spinner Counter Client Clock Filler Checker Entropy Keyboard Disk Scribe \
	Painter GraphicsDemo Compositor Display Terminal Storage Author Reader Hoarder Churner Streamer Inspector Replayer
DOMAIN_MODULE_DIR := $(BUILD_DIR)/modules/Domains
DOMAIN_MODULES := $(patsubst %,$(DOMAIN_MODULE_DIR)/%.swiftmodule,$(DOMAINS))
DOMAIN_CHECK := Tools/check-domain.sh

# The protocols: Swift modules in Protocols/<Name>/, each the messages of one kind of service, which
# the domains that serve it and those that use it import. A message that carries a capability needs
# a witness only the kernel's package can make, so a protocol is built in that package; otherwise it
# follows the domain rules, importing someOS and the libraries alone.
PROTOCOLS := NetworkLink Block Screen Store
PROTOCOL_MODULE_DIR := $(BUILD_DIR)/modules/Protocols
PROTOCOL_MODULES := $(patsubst %,$(PROTOCOL_MODULE_DIR)/%.swiftmodule,$(PROTOCOLS))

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
CORE_SOURCES += Tests/Boot/ExceptionMigration.swift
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
# - Core sees Support, Arch, Drivers, someOS and the domains. It also needs the directories of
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
CORE_SEARCH_PATHS := -I $(SUPPORT_MODULE_DIR) -I $(PLATFORM_MODULE_DIR) -I $(ARCH_MODULE_DIR) -I $(ARCH_INCLUDE_DIR) \
	$(if $(DRIVERS_SOURCES),-I $(DRIVERS_MODULE_DIR)) -I $(CONCURRENCY_MODULE_DIR) -I $(SOMEOS_MODULE_DIR) \
	-I $(SWIFT_LIBRARY_MODULE_DIR) -I $(PROTOCOL_MODULE_DIR) -I $(DOMAIN_MODULE_DIR)
SWIFT_LIBRARY_SEARCH_PATHS := -I $(CONCURRENCY_MODULE_DIR)
PROTOCOL_SEARCH_PATHS := -I $(SOMEOS_MODULE_DIR) -I $(SWIFT_LIBRARY_MODULE_DIR) -I $(CONCURRENCY_MODULE_DIR)
DOMAIN_SEARCH_PATHS := -I $(SOMEOS_MODULE_DIR) -I $(SWIFT_LIBRARY_MODULE_DIR) -I $(PROTOCOL_MODULE_DIR) \
	-I $(CONCURRENCY_MODULE_DIR)

# The assembler's flags: the same target, with debug line information for the debugger, the
# directory of CPUState.h and BoxFrame.h, the constants the assembly files share, and the directory
# of the programs' images, which the bundle includes.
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
	$(REJECTED_SOURCES_DIR)/Core/*.swift $(REJECTED_SOURCES_DIR)/Domain/*.swift))

# Sources a typed domain may hold, which must build as a domain does: the domain rules must not refuse
# what a domain needs.
ACCEPTED_DOMAIN_SOURCES := $(sort $(wildcard Tests/Build/Accepted/Domain/*.swift))

# The panic a task gives when its code switches its thread: the text of `taskSwitchesReason` in
# Kernel/Core/Threads/Scheduler.swift. test-task-switch requires it, raised in that file.
TASK_SWITCH_PANIC_REASON := a task cannot block or switch its thread
TASK_SWITCH_PANIC_LINE := $(SYSTEM_NAME): PANIC: $(TASK_SWITCH_PANIC_REASON) (Core/Scheduler.swift:

# The start of a rejected source's first line, before the error it must fail with.
EXPECTED_ERROR_PREFIX := // expect-error:

# The reason the deliberately panicking kernel gives: the text of its `panic` call in
# Kernel/Core/Boot/KernelMain.swift. test-panic accepts this panic and no other.
SELFTEST_PANIC_REASON := deliberate panic for the boot test

# The start of the line every kernel prints once Swift runs, before its self-test variant ends it:
# `kernelMain` in Kernel/Core/Boot/KernelMain.swift. test-hang requires it, so a kernel that hangs
# before it reaches Swift does not pass for the deliberate halt.
BANNER_LINE_START := $(SYSTEM_NAME): running on

# The memory line the normal boot prints on the machine of QEMU_MACHINE_FLAGS, whose `-m 128M` gives
# 128 MiB of RAM from 0x4000_0000 (the device tree's `/memory@40000000` node, `reg` entry 0): the
# text of `memoryLineStart` in Kernel/Core/Boot/KernelMain.swift and the stretch. test-boot
# requires it.
BOOT_RAM_START := 0x0000000040000000
BOOT_RAM_END := 0x0000000048000000
BOOT_MEMORY_LINE := $(SYSTEM_NAME): memory $(BOOT_RAM_START)..<$(BOOT_RAM_END)

# The memory test's machine: the same flags with more RAM. A later `-m` replaces the earlier one.
LARGER_MEMORY := 256M

# The memory line the kernel must print on that machine, 256 MiB from the same start, read from
# the device tree and not assumed: the same text as BOOT_MEMORY_LINE with the larger stretch.
# test-memory requires it.
LARGER_RAM_END := 0x0000000050000000
LARGER_MEMORY_LINE := $(SYSTEM_NAME): memory $(BOOT_RAM_START)..<$(LARGER_RAM_END)

# The start of the page line, before its counts: the text of `pageLineStart` in
# Kernel/Core/Boot/KernelMain.swift.
PAGE_LINE_START := $(SYSTEM_NAME): page frames:

# The size of a page frame: the 4 KiB translation granule, PAGE_SIZE in
# Kernel/Arch/aarch64/Boot/kernel.ld.
PAGE_FRAME_BYTES := 4096

# page-line: the page line the image $(1) must print on a machine whose RAM runs from $(2) to $(3):
# every frame of that RAM, then the free ones, those above the image's end, `__kernel_end`, read
# from the image, less the bitmap's pages: one bit per frame, rounded up to whole pages.
page-line = $(PAGE_LINE_START) $(shell echo $$((($(3) - $(2)) / $(PAGE_FRAME_BYTES)))), free $(shell \
	echo $$((($(3) - $(call probe-address,$(1),__kernel_end)) / $(PAGE_FRAME_BYTES) - \
	(($(3) - $(2)) / $(PAGE_FRAME_BYTES) + 8 * $(PAGE_FRAME_BYTES) - 1) / (8 * $(PAGE_FRAME_BYTES)))))

# The reason the kernel built to claim its console twice panics with: the inventory refuses the
# second claim of the one console node, `DiscoveryError.noSuchDevice.reason` in
# Kernel/Drivers/Discovery/DiscoveryError.swift. test-second-owner accepts this panic and no other.
SECOND_OWNER_PANIC_REASON := the device tree has no such device

# How many timer interrupts a boot that gets past discovery takes before it ends: `ticksBeforeEnd` in
# Kernel/Core/Boot/BootTicks.swift, which waits for that many ticks. test-boot, test-panic and
# test-memory require at least this many IRQs in QEMU's log before the power-off.
TICK_INTERRUPTS := 3

# The start of the timer line the normal boot prints on the machine of QEMU_MACHINE_FLAGS: the text
# of `timerLineStart` in Kernel/Core/Boot/BootTicks.swift and the ID of the timer's interrupt, 27:
# entry 2 of the `/timer` node's `interrupts` is private peripheral interrupt 11 (`<1 11 0x304>`,
# observed in QEMU 11.1.4's device tree), and private peripheral interrupt n is ID 16 + n (Arm IHI
# 0048B.b, 2.2.1). test-boot requires it.
TIMER_LINE_START := $(SYSTEM_NAME): timer interrupt 27, counter at

# The line of the last tick the normal boot waits for: the text of `tickLineStart` and
# `ticksBeforeEnd` in Kernel/Core/Boot/BootTicks.swift. test-boot requires it.
LAST_TICK_LINE := $(SYSTEM_NAME): tick $(TICK_INTERRUPTS)

# The line the normal boot prints once every core of QEMU_MACHINE_FLAGS has started and ticked on
# its own timer: the text of `run(writingTo:)` in Kernel/Core/Boot/CoreStartup.swift. test-boot
# requires it.
CORES_LINE := $(SYSTEM_NAME): cpus: $(QEMU_CORES) started, each ticking on its own timer

# The two lines of the cores' demonstration, which the normal boot prints after the cores' line when
# more than one core runs: `spinnersLine` and `wakeLine` in Kernel/Core/Boot/CoresDemonstration.swift.
# test-boot requires both, and the twins' BOX_TWINS_AT_ONCE_LINE, with QEMU_CORES above 1.
CORES_AT_ONCE_LINE := $(SYSTEM_NAME): domains spinner and twin: ran their own code at once, on two cores
CORES_WAKE_LINE := $(SYSTEM_NAME): cores: a thread made ready while another core idled ran there before its next tick
cores-line-arguments = $(if $(filter-out 1,$(QEMU_CORES)),--expect-line-start '$(CORES_AT_ONCE_LINE)' \
	--expect-line-start '$(CORES_WAKE_LINE)' --expect-line-start '$(BOX_TWINS_AT_ONCE_LINE)')

# The line a panic prints before its own when another core did not stop in time:
# `coresNotStoppedLine` in Kernel/Core/Panic/Panic.swift. Every test that expects a panic rejects it,
# so a panic that stopped no other core fails.
CORES_NOT_STOPPED_LINE := $(SYSTEM_NAME): a core did not stop before the panic

# The four lines of the heap's demonstration, which the normal boot prints after its ticks: the text
# of `lineStart` and the lines' words in Kernel/Core/Boot/HeapDemonstration.swift. The first region
# is 64 pages, `pagesPerGrowth` in Kernel/Core/Memory/KernelHeap.swift. test-boot requires all four.
HEAP_REGION_LINE := $(SYSTEM_NAME): heap: 1 region of 262144 bytes
HEAP_COLLECTIONS_LINE := $(SYSTEM_NAME): heap: list sum 5050, array count 100, squares[12] = 144
HEAP_COPY_LINE := $(SYSTEM_NAME): heap: a changed copy left its original alone
HEAP_RETURNED_LINE := $(SYSTEM_NAME): heap: all memory of the demonstration was returned

# The six lines of the threads' demonstration, which the normal boot prints after the heap's: the
# text of `lineStart` and the lines' words in Kernel/Core/Boot/ThreadDemonstration.swift, whose two
# threads write three rounds each, taking turns, whose boot thread sleeps `sleepTicks`, 5, whose
# producer hands `roundCount`, 3, numbers to the consumer, and whose two threads check the
# callee-saved registers across switches. test-boot requires all six.
THREAD_ORDER_LINE := $(SYSTEM_NAME): threads: ping 1, pong 1, ping 2, pong 2, ping 3, pong 3
THREAD_END_LINE := $(SYSTEM_NAME): threads: both finished, stacks returned
THREAD_SLEEP_LINE := $(SYSTEM_NAME): threads: slept 5 ticks, woke at tick 5 or later
THREAD_EVENT_LINE := $(SYSTEM_NAME): threads: consumer took 1, 2, 3 from the producer
THREAD_JOIN_LINE := $(SYSTEM_NAME): threads: joined
THREAD_REGISTER_LINE := $(SYSTEM_NAME): threads: callee-saved registers survived the switch

# The lines of two writers on one full console channel (test-console-writers).
CONSOLE_DRAIN_LINE := $(SYSTEM_NAME): console: one drain woke both writers
CONSOLE_STOP_LINE := $(SYSTEM_NAME): console: stop reached the second writer

# The lines of one round of the Swift programs (test-swift-apps), $(1) its number: printing, refused at
# a line feed, at exit and at a full buffer, stopped while waiting for room, then printing again; with a
# heap: arrays, strings and objects, memory that runs out, a block given back twice, and a stop with
# blocks in use; and what `identity` printed of the system, compared with its source. Then the line of
# both rounds.
SWIFT_APPS_LINE := $(SYSTEM_NAME): apps:
SWIFT_APPS_WELL := exited with 0, every byte as expected
swift-apps-round-arguments = $(foreach program,version printer longline, \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): $(program) without a console: exited with 1.') \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): version: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): printer, first: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): printer, second: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): longline: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): longline, stopped while it waited: stopped by its parent, every byte as expected' \
	$(foreach program,statistics objects copies, \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): $(program): $(SWIFT_APPS_WELL)') \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): exhaustion: every byte as expected, refused memory: 1, stopped by a fault: breakpoint at' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): doublefree: every byte as expected, refused memory: 0, stopped by a fault: undefined instruction at' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): copies, stopped while it waited: stopped by its parent, every byte as expected' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): statistics, after the rest: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity printed [$(SWIFT_VERSION_BANNER)]' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity printed [$(SWIFT_VERSION_NUMBERS)]' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity printed [checks: as expected]' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity: exited with 0' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): version, after the rest: $(SWIFT_APPS_WELL)'
SWIFT_APPS_END_LINE := $(SWIFT_APPS_LINE) both rounds left nothing behind

# The lines of the sweeps that end a typed domain at each of its kernel entries or waits (test-domain-stops),
# one for each in order: each line then says how many rounds there were, which varies by a few. Then the line
# of the stop inside an entry, and the start of the one that counts the faults the sweeps made.
STOPS_LINE := $(SYSTEM_NAME): domain stops:
STOPS_FILLER_LINE := $(STOPS_LINE) filler stopped at each kernel entry, and everything came back:
STOPS_FILLER_WAIT_LINE := $(STOPS_LINE) filler stopped at each wait, and everything came back:
STOPS_CHECKER_LINE := $(STOPS_LINE) checker stopped at each kernel entry, and everything came back:
STOPS_CHECKER_WAIT_LINE := $(STOPS_LINE) checker stopped at each wait, and everything came back:
STOPS_PING_LINE := $(STOPS_LINE) ping stopped at each kernel entry, and everything came back:
STOPS_PING_WAIT_LINE := $(STOPS_LINE) ping stopped at each wait, and everything came back:
STOPS_PONG_LINE := $(STOPS_LINE) pong stopped at each kernel entry, and everything came back:
STOPS_PONG_WAIT_LINE := $(STOPS_LINE) pong stopped at each wait, and everything came back:
STOPS_ENTROPY_LINE := $(STOPS_LINE) entropy stopped at each kernel entry, and everything came back:
STOPS_ENTROPY_WAIT_LINE := $(STOPS_LINE) entropy stopped at each wait, and everything came back:
STOPS_RESTART_LINE := $(STOPS_LINE) counter faulted at each kernel entry, and everything came back:
STOPS_ASKED_LINE := $(STOPS_LINE) counter asked to stop and faulted at each kernel entry, and everything came back:
STOPS_ASKED_WAIT_LINE := $(STOPS_LINE) counter asked to stop at each wait, and everything came back:
STOPS_CONSOLE_LINE := $(STOPS_LINE) a domain waiting in a full console ended
STOPS_FAULTS_LINE := $(STOPS_LINE) faults contained:

# The six lines of the tasks' demonstrations, which the normal boot prints after the threads': the
# text of `lineStart` and the lines' words in Kernel/Core/Boot/TaskDemonstration.swift, whose ten
# tasks increment an actor a hundred times each and whose group sums 1 to `groupLimit`, 100, and in
# Kernel/Core/Boot/TaskSleepDemonstration.swift, whose task sleeps `sleepTicks`, 3, then
# `sleepMilliseconds`, 10, from three points of a tick, and which cancels one task and
# `cancelledGroupSize`, 40, more. test-boot requires all six.
TASK_ACTOR_LINE := $(SYSTEM_NAME): tasks: actor counted 1000
TASK_GROUP_LINE := $(SYSTEM_NAME): tasks: group sum 5050
TASK_SLEEP_LINE := $(SYSTEM_NAME): tasks: slept 3 ticks
TASK_DURATION_LINE := $(SYSTEM_NAME): tasks: slept 10 ms from three points of a tick
TASK_CANCEL_LINE := $(SYSTEM_NAME): tasks: cancelled 41 sleepers
TASK_QUEUE_LINE := $(SYSTEM_NAME): tasks: a sleeper woke while the queue stayed full

# The lines of the boxes' demonstrations (Kernel/Core/Boot/DomainDemonstration.swift, with
# TwinDemonstration and BoxTurnoverDemonstration), each with how its box ended:
# - the first box's line, written at EL0 through its console capability;
# - the C boxes' lines, and the box whose writable code the loader refused;
# - four boxes stopped by a fault: a write and a fetch at the kernel's first page, whose address the
#   recipe reads from the image, a fetch from the box's stack 16 bytes below its top
#   (BoxLayout.stack), and an undefined instruction, the first of the box's program
#   (BoxLayout.programBase);
# - the sandbox's four refusals (Programs/sandbox.S);
# - the spinner, stopped by its parent;
# - the twins' last rounds, their endings and that they ran interleaved;
# - the boxes that ran in turn and gave everything back.
# The recipes quote each line with single quotes, so no line may hold an apostrophe.
BOX_HELLO_LINE := $(SYSTEM_NAME): box first: hello from EL0
BOX_EXIT_LINE := $(SYSTEM_NAME): box first: exited with 0
BOX_C_HELLO_LINE := $(SYSTEM_NAME): box hello: hello from a box, in C
BOX_C_EXIT_LINE := $(SYSTEM_NAME): box hello: exited with 0
BOX_HEAP_LINE := $(SYSTEM_NAME): box grower: 4 pages of heap, zero and writable
BOX_HEAP_REFUSED_LINE := $(SYSTEM_NAME): box grower: 1000 more pages refused, as the budget holds fewer
BOX_HEAP_PAST_STACK_LINE := $(SYSTEM_NAME): box grower: a heap past the stack refused
BOX_HEAP_EXIT_LINE := $(SYSTEM_NAME): box grower: exited with 0
BOX_HEAP_EDGE_LINE := $(SYSTEM_NAME): box heapedge: the most its budget holds, across a table line, after refusals that changed nothing
BOX_HEAP_EDGE_EXIT_LINE := $(SYSTEM_NAME): box heapedge: exited with 0
BOX_WRITABLE_CODE_LINE := $(SYSTEM_NAME): box writablecode: not started: a segment is both writable and executable
# What primes prints on its one long line: the primes below 1000, longer than the console
# channel holds, which must still arrive as one line. Make joins the continued lines with a space.
PRIMES_BELOW_1000 := 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67 71 73 79 83 89 97 101 103 107 109 113 127 \
	131 137 139 149 151 157 163 167 173 179 181 191 193 197 199 211 223 227 229 233 239 241 251 257 \
	263 269 271 277 281 283 293 307 311 313 317 331 337 347 349 353 359 367 373 379 383 389 397 401 \
	409 419 421 431 433 439 443 449 457 461 463 467 479 487 491 499 503 509 521 523 541 547 557 563 \
	569 571 577 587 593 599 601 607 613 617 619 631 641 643 647 653 659 661 673 677 683 691 701 709 \
	719 727 733 739 743 751 757 761 769 773 787 797 809 811 821 823 827 829 839 853 857 859 863 877 \
	881 883 887 907 911 919 929 937 941 947 953 967 971 977 983 991 997
BOX_PRIMES_LINE := $(SYSTEM_NAME): box primes: $(PRIMES_BELOW_1000)
BOX_PRIMES_SUMMARY_LINE := $(SYSTEM_NAME): box primes: 168 primes below 1000, sorted, 4 checks passed
BOX_PRIMES_GOODBYE_LINE := $(SYSTEM_NAME): box primes: the exit handler ran, unflushed
BOX_PRIMES_EXIT_LINE := $(SYSTEM_NAME): box primes: exited with 0
BOX_FPSTATE_LINE := $(SYSTEM_NAME): box fpstate: kept its rounding mode, flags and thread word through calls and ticks
BOX_FPSTATE_EXIT_LINE := $(SYSTEM_NAME): box fpstate: exited with 0
BOX_SHARED_REGISTERS_LINE := $(SYSTEM_NAME): box fpstate: the kernel kept its own floating-point control, flags and thread word
BOX_INTRUDER_LINE_START := $(SYSTEM_NAME): box intruder: stopped by a fault: write at
BOX_HIJACKER_LINE_START := $(SYSTEM_NAME): box hijacker: stopped by a fault: execute at
BOX_STACKRUNNER_LINE := $(SYSTEM_NAME): box stackrunner: stopped by a fault: execute at 0x000000fffffffff0
BOX_UNDEFINED_LINE := $(SYSTEM_NAME): box undefined: stopped by a fault: undefined instruction at 0x0000008000000000
BOX_SANDBOX_HANDLE_LINE := $(SYSTEM_NAME): box sandbox: handle 7 refused, as it was never granted
BOX_SANDBOX_KERNEL_LINE := $(SYSTEM_NAME): box sandbox: kernel memory refused as a buffer
BOX_SANDBOX_UNMAPPED_LINE := $(SYSTEM_NAME): box sandbox: a buffer past the end of the box refused
BOX_SANDBOX_CALL_LINE := $(SYSTEM_NAME): box sandbox: call 99 refused, as there is none
BOX_SANDBOX_EXIT_LINE := $(SYSTEM_NAME): box sandbox: exited with 0
BOX_SPINNER_LINE := $(SYSTEM_NAME): box spinner: stopped by its parent
BOX_FLOODER_LINE := $(SYSTEM_NAME): box flooder: stopped by its parent
BOX_FLOODER_WAIT_LINE := $(SYSTEM_NAME): box flooder: was waiting for room in its console, and ended within a tick of the stop
BOX_LEFT_ROUND_LINE := $(SYSTEM_NAME): box left: round 3, my word still mine
BOX_RIGHT_ROUND_LINE := $(SYSTEM_NAME): box right: round 3, my word still mine
BOX_LEFT_EXIT_LINE := $(SYSTEM_NAME): box left: exited with 0
BOX_RIGHT_EXIT_LINE := $(SYSTEM_NAME): box right: exited with 0
BOX_TWINS_LINE := $(SYSTEM_NAME): boxes left and right: ran interleaved, each keeping its own word at the same address
# The line the twins print when more than one core runs: `atOnceLine` in
# Kernel/Core/Boot/TwinDemonstration.swift. test-boot requires it with QEMU_CORES above 1.
BOX_TWINS_AT_ONCE_LINE := $(SYSTEM_NAME): boxes left and right: ran their code at once, on two cores
BOX_TURNOVER_LINE := $(SYSTEM_NAME): boxes: 300 ran in turn, and every page frame, heap byte, thread stack and identifier came back

# The typed domains' lines (Kernel/Core/Boot/TypedDomainDemonstration.swift, ChannelDemonstration.swift,
# Domains/): greeter's own line, its ending, and the kernel's check that its heap and its jobs were its
# own; ping's and pong's lines, among them ping's checks of a cancelled wake and of the slots it sent
# away, and pong's ready line, longer than a console's buffer.
DOMAIN_GREETER_LINE := $(SYSTEM_NAME): domain greeter: hello from a typed domain: 512 numbers summed to 131328 in 4 tasks
DOMAIN_GREETER_END_LINE := $(SYSTEM_NAME): domain greeter: finished
DOMAIN_GREETER_OWN_LINE := $(SYSTEM_NAME): domain greeter: its objects lived in its own heap, all freed by its end, and its \
	jobs ran on its own thread
DOMAIN_PING_LINE := $(SYSTEM_NAME): domain ping: 1000 round trips with pong over a channel of 4, each answered on the \
	sender it carried
DOMAIN_PING_CANCEL_LINE := $(SYSTEM_NAME): domain ping: a wait cancelled with its task threw cancelled
DOMAIN_PING_WAKE_LINE := $(SYSTEM_NAME): domain ping: a woken sender cancelled before it sent let the next one through
DOMAIN_PING_CHARGE_LINE := $(SYSTEM_NAME): domain ping: channels sent away inside messages still counted against it: \
	refused after
DOMAIN_PONG_READY_LINE := $(SYSTEM_NAME): domain pong: ready for requests: pong pong
DOMAIN_PONG_LINE := $(SYSTEM_NAME): domain pong: answered 1000 requests on the console ping handed it
DOMAIN_PING_END_LINE := $(SYSTEM_NAME): domain ping: finished
DOMAIN_PONG_END_LINE := $(SYSTEM_NAME): domain pong: finished
DOMAIN_CHANNELS_LINE := $(SYSTEM_NAME): domains ping and pong: every capability closed, no job left or woken late, and \
	the task ping left waiting forgotten with its heap

# The contained faults' lines (Kernel/Core/Boot/ContainmentDemonstration.swift, Domains/Faulter and
# Domains/Watcher): the watcher's wait, how each of the five faulters ended, and the turnover's line.
DOMAIN_WATCHER_LINE := $(SYSTEM_NAME): domain watcher: its channel closed when the domain holding the sender faulted
DOMAIN_OVERFLOW_END_LINE := $(SYSTEM_NAME): domain overflow: stopped by a fault: a run-time check failed at 0x
DOMAIN_INDEX_END_LINE := $(SYSTEM_NAME): domain index: stopped by a fault: a run-time check failed at 0x
DOMAIN_RECURSION_END_LINE := $(SYSTEM_NAME): domain recursion: stopped by a fault: its stack overflowed at 0x
DOMAIN_HOG_END_LINE := $(SYSTEM_NAME): domain hog: stopped by a fault: its heap ran out, asking for
DOMAIN_DIVER_END_LINE := $(SYSTEM_NAME): domain diver: stopped by a fault: its stack overflowed at 0x
DOMAIN_WATCHER_END_LINE := $(SYSTEM_NAME): domain watcher: finished
DOMAIN_TURNOVER_LINE := $(SYSTEM_NAME): domains: 200 faulted in turn; every page frame, heap byte, thread stack and \
	capability came back, and no task leaked into another thread

# The supervised domains' lines (Kernel/Core/Boot/SupervisionDemonstration.swift, Domains/Spinner,
# Domains/Counter and Domains/Client): the spinner stopped while the others ran, the counter
# restarted with its receiver, the client answered across the restart, the crasher given up on.
DOMAIN_SPINNER_END_LINE := $(SYSTEM_NAME): domain spinner: life 1 stopped by its parent
DOMAIN_SPINNER_BESIDE_LINE := $(SYSTEM_NAME): domain spinner: spun without awaiting for ticks, while other domains ran \
	their jobs beside it
DOMAIN_CLIENT_LINE := $(SYSTEM_NAME): domain client: asked the counter 10 times, got 10 answers across 1 restart
DOMAIN_COUNTER_FAULT_LINE := $(SYSTEM_NAME): domain counter: life 1 stopped by a fault: a run-time check failed at 0x
DOMAIN_COUNTER_END_LINE := $(SYSTEM_NAME): domain counter: life 2 finished
DOMAIN_CLIENT_END_LINE := $(SYSTEM_NAME): domain client: life 1 finished
DOMAIN_CRASHER_LAST_LINE := $(SYSTEM_NAME): domain crasher: life 4 stopped by a fault: a run-time check failed at 0x
DOMAIN_CRASHER_GAVE_UP_LINE := $(SYSTEM_NAME): domain crasher: its supervisor gave up after 3 restarts in 100 ticks
DOMAIN_SUPERVISED_LINE := $(SYSTEM_NAME): domains under supervision: every capability and thread stack came back

# The driver domain's lines (Kernel/Core/Boot/ClockDemonstration.swift and Domains/Clock): the
# clock's two lives over the real-time clock, and what the kernel saw of its line between and after.
DOMAIN_CLOCK_FIRST_LINE := $(SYSTEM_NAME): domain clock: set an alarm, and faults on purpose while it waits for it
DOMAIN_CLOCK_ALARMS_LINE := $(SYSTEM_NAME): domain clock: woke at the alarm its first life left, then at its own, set \
	for the next second
DOMAIN_CLOCK_TAKEN_BACK_LINE := $(SYSTEM_NAME): domain clock: its first life faulted while it waited, and its line came \
	back disabled with nobody waiting
DOMAIN_CLOCK_RETURNED_LINE := $(SYSTEM_NAME): domain clock: its second life finished, and its registers and line came back

# The page buffers' lines (Kernel/Core/Boot/BufferDemonstration.swift, Domains/Filler and
# Domains/Checker): one buffer passed both ways, the allowance, a buffer left queued and a page held
# through a fault, and what the kernel saw after.
DOMAIN_FILLER_PASSES_LINE := $(SYSTEM_NAME): domain filler: passed 16 KiB of zeroed pages to the checker and back 50 \
	times, every byte as written
DOMAIN_FILLER_ALLOWANCE_LINE := $(SYSTEM_NAME): domain filler: was refused past its allowance; a buffer it dropped gave \
	its pages back, zeroed again
DOMAIN_FILLER_QUEUED_LINE := $(SYSTEM_NAME): domain filler: ends with a buffer queued in a channel nobody reads
DOMAIN_CHECKER_LINE := $(SYSTEM_NAME): domain checker: checked every byte the filler wrote and wrote its own, then \
	faults on purpose holding a page
DOMAIN_FILLER_END_LINE := $(SYSTEM_NAME): domain filler: finished
DOMAIN_CHECKER_FAULT_LINE := $(SYSTEM_NAME): domain checker: stopped by a fault: a run-time check failed at 0x
DOMAIN_BUFFER_FRAMES_LINE := $(SYSTEM_NAME): domains filler and checker: passed one 16 KiB buffer 100 times, and the \
	kernel got it back on the frames it took for it
DOMAIN_BUFFER_RETURNED_LINE := $(SYSTEM_NAME): domains filler and checker: every page frame and slot came back, from a \
	queued buffer and a fault

# The virtio device's lines (Kernel/Core/Boot/EntropyDemonstration.swift and Domains/Entropy): the
# supervised entropy domain's first life faulting with a page out, its next life on a fresh grant,
# the request of that life the kernel refused, its's fills and its waits for the device's interrupt, and
# what the kernel saw of the driver domains' holdings after.
DOMAIN_ENTROPY_FIRST_LINE := $(SYSTEM_NAME): domain entropy: gave the device a page to fill, and faults on purpose \
	before it takes it back
DOMAIN_ENTROPY_TAKEN_BACK_LINE := $(SYSTEM_NAME): domain entropy: its first life faulted with a page out, and its next \
	life started on a fresh grant, the device reset and its allowance whole
DOMAIN_ENTROPY_REFUSED_LINE := $(SYSTEM_NAME): domain entropy: the kernel refused a request whose written segments \
	overlap, and its page came back
DOMAIN_ENTROPY_FILLS_LINE := $(SYSTEM_NAME): domain entropy: the device filled 4 KiB with random bytes, 3 times, each \
	different
DOMAIN_ENTROPY_INTERRUPTS_LINE := $(SYSTEM_NAME): domain entropy: its second life waited for the device, and woke at \
	its interrupts, one for each wait

# The disk's lines (Kernel/Core/Boot/DiskDemonstration.swift, Domains/Disk and Domains/Scribe): the
# kernel's refusal of a configuration field outside the device's window, the disk's size from its
# device's configuration, the device's failed read past the end, the scribe's reads and writes
# through the disk, the read past the end the disk refused, and how both ended.
DOMAIN_DISK_WINDOW_LINE := $(SYSTEM_NAME): domain disk: the kernel refused a configuration field outside the window \
	of its device
DOMAIN_DISK_SIZE_LINE := $(SYSTEM_NAME): domain disk: found 8192 sectors of 512 bytes, writable, with a write cache it \
	flushes
DOMAIN_DISK_STATUS_LINE := $(SYSTEM_NAME): domain disk: its device failed a read past the end of the disk, and the \
	status said so
DOMAIN_SCRIBE_LINE := $(SYSTEM_NAME): domain scribe: read 64 KiB the host wrote, every byte as written, and wrote 64 KiB back
DOMAIN_SCRIBE_REFUSED_LINE := $(SYSTEM_NAME): domain scribe: the disk refused a read past its end before its device saw \
	it, and gave its buffer back
DOMAIN_DISK_SERVED_LINE := $(SYSTEM_NAME): domain disk: served 5 requests, 3 of them on its device, and finished when its \
	client let go
DOMAIN_SCRIBE_END_LINE := $(SYSTEM_NAME): domain scribe: finished
DOMAIN_DISK_END_LINE := $(SYSTEM_NAME): domain disk: finished

# The store's lines (Kernel/Core/Boot/StorageDemonstration.swift, Domains/Storage, Domains/Author and
# Domains/Reader): what the storage domain found in its blocks, what the author found, its commit, its
# dropped transaction, its diary refused through its other collection, its cancelled commit, and its
# way back to the first edition; what the reader read, what it was refused, and what its snapshots show
# in the end; and how they ended. What the domains found, the commits and the edition read differ
# between the boots on an image (test-store).
STORE_EMPTY_LINE := $(SYSTEM_NAME): domain storage: opened an empty store of 3 MiB
STORE_NO_DOCUMENT_LINE := $(SYSTEM_NAME): domain author: found no document of its own, and writes the first
STORE_LARGE_EMPTY_LINE := $(SYSTEM_NAME): domain storage: opened an empty store of 1048575 MiB
STORE_LARGE_KEPT_LINE := $(SYSTEM_NAME): domain storage: opened a store of 1048575 MiB, published 5 times, with room for
STORE_FIRST_COMMIT_LINE := $(SYSTEM_NAME): domain author: committed edition 1 as revision 1 and read it back, and the \
	snapshot opened before shows none of it
STORE_KEPT_LINE := $(SYSTEM_NAME): domain storage: opened a store of 3 MiB, published 5 times, with room for
STORE_DOCUMENT_LINE := $(SYSTEM_NAME): domain author: found edition 1 of its document, kept since the last boot
STORE_NEXT_COMMIT_LINE := $(SYSTEM_NAME): domain author: committed edition 2 as revision 4 and read it back, and the \
	snapshot opened before shows none of it
STORE_FORWARD_LINE := $(SYSTEM_NAME): domain author: found edition 1 of its document, which a boot went back to, and goes \
	forward from edition 2
STORE_THIRD_COMMIT_LINE := $(SYSTEM_NAME): domain author: committed edition 3 as revision 7 and read it back, and the \
	snapshot opened before shows none of it
STORE_BACK_LINE := $(SYSTEM_NAME): domain author: went back to edition 1 as revision
STORE_FIRST_BACK_LINE := $(STORE_BACK_LINE) 3, and revision 2 still holds edition 1
STORE_NEXT_BACK_LINE := $(STORE_BACK_LINE) 6, and revision 5 still holds edition 2
STORE_THIRD_BACK_LINE := $(STORE_BACK_LINE) 9, and revision 8 still holds edition 3
STORE_DROPPED_LINE := $(SYSTEM_NAME): domain author: was refused a second transaction beside its first, \
	dropped that, and the next began where it had
STORE_CANCELLED_LINE := $(SYSTEM_NAME): domain author: cancelled a commit on its way, and the base of the next \
	transaction told that it was done
STORE_DIARY_LINE := $(SYSTEM_NAME): domain author: was refused its diary from another collection, by a link and by an \
	entry, and a type with a name of the store
STORE_READ_END := by its own right, and the same through a snapshot the author sent
STORE_FIRST_READ_LINE := $(SYSTEM_NAME): domain reader: read edition 1 $(STORE_READ_END)
STORE_NEXT_READ_LINE := $(SYSTEM_NAME): domain reader: read edition 2 $(STORE_READ_END)
STORE_READ_ONLY_LINE := $(SYSTEM_NAME): domain reader: was refused a transaction, and every change it asked for by hand
STORE_GUESS_LINE := $(SYSTEM_NAME): domain reader: was refused a page of the diary the author keeps, though it worked \
	out its digest
STORE_UNCHANGED_END := through both snapshots after two more and the end of the author, and the next by its number
STORE_FIRST_UNCHANGED_LINE := $(SYSTEM_NAME): domain reader: still read revision 1 $(STORE_UNCHANGED_END)
STORE_NEXT_UNCHANGED_LINE := $(SYSTEM_NAME): domain reader: still read revision 4 $(STORE_UNCHANGED_END)
STORE_THIRD_UNCHANGED_LINE := $(SYSTEM_NAME): domain reader: still read revision 7 $(STORE_UNCHANGED_END)
STORE_READER_END_LINE := $(SYSTEM_NAME): domain reader: finished
STORE_SERVED_LINE := $(SYSTEM_NAME): domain storage: served its clients until they let go
STORE_AUTHOR_END_LINE := $(SYSTEM_NAME): domain author: finished
STORE_STORAGE_END_LINE := $(SYSTEM_NAME): domain storage: finished

# The lines of a storage domain whose first life faults in the commit (every boot on an image): the
# author's loss, what it learned from the next life, the fault, and the kernel's word on the lives,
# for each point of a commit (Domains/Storage/StorageFault.swift). Every boot faults before the
# superblock; test-storage-faults at the other points too.
STORE_LOST_IN_COMMIT_LINE := $(SYSTEM_NAME): domain author: lost the storage domain in its commit, and waits for the next
STORE_REPEATED_LINE := $(SYSTEM_NAME): domain author: found its commit not done by the next storage domain, and repeats it
STORE_NOT_REPEATED_LINE := $(SYSTEM_NAME): domain author: found its commit done by the next storage domain, and does not \
	repeat it
STORE_FAULTED_LINE := $(SYSTEM_NAME): domain storage: stopped by a fault: a run-time check failed at 0x
STORE_LIVES_END := , and the next opened the store through the same disk domain
STORE_LIVES_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, before its superblock$(STORE_LIVES_END)
STORE_LIVES_FLUSH_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, before its first flush$(STORE_LIVES_END)
STORE_LIVES_QUEUED_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, with its superblock on its \
	way$(STORE_LIVES_END)
STORE_LIVES_ANSWER_LINE := $(SYSTEM_NAME): storage: its first life faulted after a commit, before its answer$(STORE_LIVES_END)

# The lines of a disk on which the storage domain may open no store, by what is unfit in it
# (test-unfit-disks): the storage domain refuses it, the author finds no store, and the reader gets
# nothing to read.
UNFIT_LINE_START := $(SYSTEM_NAME): domain storage: opened no store:
UNFIT_NOT_NEW := it holds no store and is not marked as new, and is left as it is
UNFIT_FORMAT := its format is not one this domain knows, and is left as it is
unfit-reason-null := $(UNFIT_NOT_NEW)
unfit-reason-read-only := the disk is read-only
unfit-reason-no-flush := the disk has no way to make a write durable
unfit-reason-short := it was given too few blocks
unfit-reason-first-version := $(UNFIT_FORMAT)
unfit-reason-later-version := $(UNFIT_FORMAT)
unfit-reason-two-stores := block 2 is damaged, and is left as it is
unfit-reason-grown := its store was made for 768 blocks, and is left as it is
unfit-reason-torn-mark := $(UNFIT_NOT_NEW)
unfit-reason-other-mark := $(UNFIT_NOT_NEW)
STORE_LOST_LINE := $(SYSTEM_NAME): domain author: lost its store: the storage domain is gone
STORE_UNSENT_LINE := $(SYSTEM_NAME): domain reader: was sent no snapshot: the author is gone

# The lines of a client that reaches every limit of the store (test-storage-limits, Domains/Hoarder):
# of an object, of a transaction, of none in a collection, of a collection's policy, of the sessions at
# once, and of all of them together; and that of the storage domain before it, which may make no store.
LIMITS_UNTRUSTED_LINE := $(SYSTEM_NAME): domain storage: opened no store: it holds no store and is not marked as new, and \
	is left as it is
LIMITS_EMPTY_LINE := $(SYSTEM_NAME): domain storage: opened an empty store of 52 MiB
LIMITS_OBJECT_LINE := $(SYSTEM_NAME): domain hoarder: stored an object of 65488 bytes and one of 512 links, and was \
	refused one more of each
LIMITS_TRANSACTION_LINE := $(SYSTEM_NAME): domain hoarder: committed 512 entries for the 256 objects one session is shown, \
	and was refused one more of each, and a second transaction
LIMITS_COLLECTION_LINE := $(SYSTEM_NAME): domain hoarder: grew the collection to 1024 entries, removed 512 at once, and \
	went back with an object it was shown before
LIMITS_POLICY_LINE := $(SYSTEM_NAME): domain hoarder: was refused a transaction by a right that says its collection keeps \
	no history, and read it by that
LIMITS_SESSIONS_LINE := $(SYSTEM_NAME): domain hoarder: opened 4 sessions and was refused one more, and 64 times dropped \
	one and opened the next at once
LIMITS_TOGETHER_LINE := $(SYSTEM_NAME): domain hoarder: filled 4 transactions on as many collections at once, with large \
	values too, was refused a session more, and committed them all
LIMITS_END_LINE := $(SYSTEM_NAME): domain hoarder: finished

# The lines of a client that has the storage domain make room (test-storage-space, Domains/Churner): that it
# found every commit, though the storage domain ended while it made room; that a full store takes removals, and
# has room again once the snapshot is gone that kept what was removed; that a client may wait for room; that
# what an open transaction stored stays; and those of the storage domain, which says what it freed, and of the kernel, which says where it faulted.
SPACE_CHURN_LINE := $(SYSTEM_NAME): domain churner: made its commits beside a snapshot of revision
SPACE_LOST_LINE := $(SYSTEM_NAME): domain churner: lost the storage domain, and goes on with the next
SPACE_FULL_LINE := $(SYSTEM_NAME): domain churner: filled the store, and removed 6 leaves there one by one, which a \
	snapshot kept: no room for as many
SPACE_UNPINNED_LINE := $(SYSTEM_NAME): domain churner: found room once it let the snapshot go
SPACE_WAIT_LINE := $(SYSTEM_NAME): domain churner: gave up a wait for room, and was served while it waited again
SPACE_STORED_LINE := $(SYSTEM_NAME): domain churner: committed what it had stored before room was made
SPACE_DONE_LINE := $(SYSTEM_NAME): domain churner: removed every leaf, lost no commit and made none twice
SPACE_LOSS_LINE := $(SYSTEM_NAME): domain churner: lost a commit
SPACE_FREED_LINE := $(SYSTEM_NAME): domain storage: made room
SPACE_FIRST_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 1 of making room, and the next opened
SPACE_LATER_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 333 of making room, and the next opened
SPACE_AWAITED_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted making room that a client waited for, and the \
	next opened

# The lines of a client with values larger than any object (test-large-values, Domains/Streamer): that it wrote
# over its own, unseen by others, more than the disk holds; that it wrote a film of 261 pieces, and changed, cut
# and renamed it, all or nothing; that it was refused what it may not ask; that it went back from changes; that a
# call it gave up was done whole or not at all; and that each commit is there once. Then the kernel's, which say
# where the storage domain faulted.
LARGE_REWRITE_LINE := $(SYSTEM_NAME): domain streamer: wrote over what it had not committed, more than the disk holds
LARGE_FILM_LINE := $(SYSTEM_NAME): domain streamer: committed a film of 17011474 bytes, written through one session
LARGE_REFUSED_LINE := $(SYSTEM_NAME): domain streamer: was refused what a large value has not
LARGE_BACK_LINE := $(SYSTEM_NAME): domain streamer: changed the film, went back, and found it as it was
LARGE_CANCELLED_LINE := $(SYSTEM_NAME): domain streamer: gave a write up, which was done whole or not at all
LARGE_CUT_LINE := $(SYSTEM_NAME): domain streamer: changed, cut and renamed the film in one commit, and a snapshot kept it
LARGE_LOST_LINE := $(SYSTEM_NAME): domain streamer: lost the storage domain, and goes on with the next
LARGE_DONE_LINE := $(SYSTEM_NAME): domain streamer: found its commit once, and every byte of it
LARGE_ROOM_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 20 of making room, and the next opened
LARGE_QUEUED_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, with its superblock on its way
LARGE_UNDONE_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, before its superblock

# The lines of the replayer (test-storage-replay, Domains/Replayer), one for each trace it did to its end, and the
# kernel's, which say where the storage domain faulted under it.
REPLAY_DONE_LINE := $(SYSTEM_NAME): domain replayer: replayed trace
REPLAY_QUEUED_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in commit 20, with its superblock on its way
REPLAY_ROOM_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 100 of making room, and the next opened
REPLAY_FLUSH_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in commit 25, before its first flush
REPLAY_ANSWER_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted after commit 15, before its answer

# The inspector's line after its second scrub (test-storage-recovery, Domains/Inspector). What it says of its first
# one depends on the damage: `Tests/Boot/damage-store.py` writes those lines down. The second line is for a scrub that
# gave way to making room (test-storage-space).
RECOVERY_SETTLED_LINE := $(SYSTEM_NAME): domain inspector: gave a scrub up, asked again, and found no copy bad any more
RECOVERY_ANEW_LINE := $(SYSTEM_NAME): domain inspector: asked anew after a scrub gave way to making room

# The screen's lines (Kernel/Core/Boot/DisplayDemonstration.swift, Domains/Painter, Domains/Compositor
# and Domains/Display): the screen the GPU reports and the frame each life of the display attaches,
# the first life's fault after frame 40, the frames each life showed, the painter's frames back in
# order, how the domains ended, and the kernel's word on the display's lives and on its frames: the
# first life's frame stopped being attached at the reset, and the frame the compositor let go of
# waited for the device's next reset.
DOMAIN_DISPLAY_MODE_LINE := $(SYSTEM_NAME): domain display: found a 640x480 screen on its first scanout
DOMAIN_DISPLAY_FRAME_LINE := $(SYSTEM_NAME): domain display: attached a frame of 300 pages, and hands it to the compositor
DOMAIN_DISPLAY_FAULT_LINE := $(SYSTEM_NAME): domain display: showed 40 frames, and faults on purpose
DOMAIN_DISPLAY_SHOWN_LINE := $(SYSTEM_NAME): domain display: showed 80 frames
DOMAIN_DISPLAY_FAULTED_LINE := $(SYSTEM_NAME): domain display: stopped by a fault: a run-time check failed at 0x
DOMAIN_DISPLAY_END_LINE := $(SYSTEM_NAME): domain display: finished
DOMAIN_PAINTER_LINE := $(SYSTEM_NAME): domain painter: drew 120 frames into 2 surfaces, and had each frame back in order, \
	shown
DOMAIN_PAINTER_END_LINE := $(SYSTEM_NAME): domain painter: finished
DOMAIN_COMPOSITOR_LINE := $(SYSTEM_NAME): domain compositor: showed frames 1 to 40 and 41 to 120, each run through one \
	life of the display
DOMAIN_COMPOSITOR_END_LINE := $(SYSTEM_NAME): domain compositor: finished
DISPLAY_LIVES_LINE := $(SYSTEM_NAME): display: its first life faulted, and its next life started on a fresh grant over \
	a reset device
DISPLAY_DETACHED_LINE := $(SYSTEM_NAME): display: the frame the first life handed over stopped being attached when the \
	device was reset
DISPLAY_KEPT_LINE := $(SYSTEM_NAME): display: the frame the compositor let go of went back only after its device was reset

# What the kernel saw of the driver domains' holdings after the entropy, the disk and the display
# demonstrations (Kernel/Core/Boot/DriverDemonstration.swift).
DOMAINS_UNDER_DRIVERS_LINE := $(SYSTEM_NAME): domains under drivers: every page frame, buffer and interrupt line came back

# The lines of a display that refuses its screen and ends without a fault (test-display-refused,
# test-short-replies): the compositor finds no display, the painter loses the compositor, and the boot
# goes on.
DISPLAY_REFUSED_MODE_LINE := $(SYSTEM_NAME): domain display: shows only a 640x480 screen
COMPOSITOR_NO_DISPLAY_LINE := $(SYSTEM_NAME): domain compositor: found no display
PAINTER_NO_COMPOSITOR_LINE := $(SYSTEM_NAME): domain painter: lost its compositor

# The lines of the disk's departures on purpose (test-disk-departures, Kernel/Core/Boot/DiskDemonstration.swift):
# the disk leaves around the scribe's write, request 2, before receiving it, with it received and
# with it served; the scribe finds its answer's channel closed, and the kernel says after each round
# that the scribe ended and the device and every page came back.
DISK_DEPARTURE_BEFORE_LINE := $(SYSTEM_NAME): domain disk: leaves on purpose before it receives request 2
DISK_DEPARTURE_RECEIVED_LINE := $(SYSTEM_NAME): domain disk: leaves on purpose with request 2 received, before serving it
DISK_DEPARTURE_SERVED_LINE := $(SYSTEM_NAME): domain disk: leaves on purpose with request 2 served, before answering it
SCRIBE_LOST_DISK_LINE := $(SYSTEM_NAME): domain scribe: lost its disk: a channel to it closed before its answer came
DISK_LEFT_BEFORE_LINE := $(SYSTEM_NAME): disk: left before receiving request 2; its client ended, and its device and \
	every page came back
DISK_LEFT_RECEIVED_LINE := $(SYSTEM_NAME): disk: left with request 2 received; its client ended, and its device and \
	every page came back
DISK_LEFT_SERVED_LINE := $(SYSTEM_NAME): disk: left with request 2 served; its client ended, and its device and every \
	page came back

# The lines of the drivers whose devices say they wrote a byte less than they did (test-short-replies):
# the entropy domain finds its page filled short, the disk cannot trust the status of its own read
# past the end nor of the scribe's read, and the display, whose screen's information is long enough,
# finds the response to its next command short of a header.
SHORT_ENTROPY_LINE := $(SYSTEM_NAME): domain entropy: the device filled its page short
SHORT_DISK_STATUS_LINE := $(SYSTEM_NAME): domain disk: its device did not say it failed a read past the end of the disk
SHORT_SCRIBE_LINE := $(SYSTEM_NAME): domain scribe: the disk did not read the host
SHORT_DISPLAY_LINE := $(SYSTEM_NAME): domain display: its device answered RESOURCE_CREATE_2D short of a response

# The virtio line (Kernel/Core/Boot/VirtioDiscovery.swift, `lineStart`): the slot of each device the
# kernel drives, found in one pass over the 32 virtio slots, as QEMU_MACHINE_FLAGS places them.
VIRTIO_LINE := $(SYSTEM_NAME): virtio: entropy at 0x000000000a003e00, block at 0x000000000a003c00, gpu at \
	0x000000000a003a00

# How many faults the typed domains of a boot take at EL1 and the kernel contains: four of the five
# ways of ContainmentDemonstration.swift fault the CPU (the fourth, a full heap, is noticed by the
# heap), shown once and warmed up once, then 40 times each in its turnover of 200: 168. Then
# SupervisionDemonstration.swift's counter faults once and its crasher on each of its four starts,
# ClockDemonstration.swift's clock once, in its first life, BufferDemonstration.swift's checker
# once, holding a page, EntropyDemonstration.swift's entropy domain once, in its first life, and
# DisplayDemonstration.swift's display once, in its first life. The exception-log check sets exactly
# these aside.
DOMAIN_CPU_FAULTS := 177

# The faults of a boot whose disk keeps a store: StorageDemonstration.swift's storage domain faults
# once more, in its first life. On the null disk it has no commit to fault in.
STORE_DOMAIN_CPU_FAULTS := 178

# Focused boots omit the unrelated demonstration faults. Each author round loses its
# first storage domain once. The space and large-value tests fault in three of four
# rounds, and the replayer in all four. Limits and refused disks take no faults.
STORAGE_FAULTS_DOMAIN_CPU_FAULTS := 4
STORAGE_SPACE_DOMAIN_CPU_FAULTS := 3
LARGE_VALUES_DOMAIN_CPU_FAULTS := 3
STORAGE_REPLAY_DOMAIN_CPU_FAULTS := 4

# preemption-point: the exception-log check's option naming where a tick that preempts a typed
# domain returns to, `arch_preempted` in the image $(1). Read by the shell when the check runs, as
# the image is built by an earlier line of the same recipe.
preemption-point = --preemption-point "$$($(LLVM_NM) $(1) | awk '$$3 == "arch_preempted" { print "0x" $$1 }')"

# demonstrations-log-flags: the exception-log check's options for a boot of the image $(1) that runs
# every demonstration: its ticks, its boxes' exceptions, its typed domains' contained faults, $(2) of
# them or those of a boot on the null disk, and their preemptions.
demonstrations-log-flags = --interrupts $(TICK_INTERRUPTS) --boxes --domain-faults $(or $(2),$(DOMAIN_CPU_FAULTS)) \
	$(call preemption-point,$(1))

# The boot test's arguments for the store's lines that every boot on an image writes, and those of
# the first boot on it.
store-line-arguments = --expect-line-start '$(STORE_DROPPED_LINE)' --expect-line-start '$(STORE_CANCELLED_LINE)' \
	--expect-line-start '$(STORE_SERVED_LINE)' --expect-line-start '$(STORE_AUTHOR_END_LINE)' \
	--expect-line-start '$(STORE_STORAGE_END_LINE)' --expect-line-start '$(STORE_LOST_IN_COMMIT_LINE)' \
	--expect-line-start '$(STORE_REPEATED_LINE)' --expect-line-start '$(STORE_FAULTED_LINE)' \
	--expect-line-start '$(STORE_LIVES_LINE)' --expect-line-start '$(STORE_DIARY_LINE)' \
	--expect-line-start '$(STORE_READ_ONLY_LINE)' --expect-line-start '$(STORE_GUESS_LINE)' \
	--expect-line-start '$(STORE_READER_END_LINE)'
store-first-line-arguments = --expect-line-start '$(STORE_EMPTY_LINE)' \
	--expect-line-start '$(STORE_NO_DOCUMENT_LINE)' --expect-line-start '$(STORE_FIRST_COMMIT_LINE)' \
	--expect-line-start '$(STORE_FIRST_READ_LINE)' --expect-line-start '$(STORE_FIRST_UNCHANGED_LINE)' \
	--expect-line-start '$(STORE_FIRST_BACK_LINE)' \
	$(store-line-arguments)

# The boot test's arguments for every line above, in $(1), the kernel image.
box-line-arguments = --expect-line-start '$(BOX_HELLO_LINE)' --expect-line-start '$(BOX_EXIT_LINE)' \
	--expect-line-start '$(BOX_C_HELLO_LINE)' --expect-line-start '$(BOX_C_EXIT_LINE)' \
	--expect-line-start '$(BOX_HEAP_LINE)' --expect-line-start '$(BOX_HEAP_REFUSED_LINE)' \
	--expect-line-start '$(BOX_HEAP_PAST_STACK_LINE)' --expect-line-start '$(BOX_HEAP_EXIT_LINE)' \
	--expect-line-start '$(BOX_HEAP_EDGE_LINE)' --expect-line-start '$(BOX_HEAP_EDGE_EXIT_LINE)' \
	--expect-line-start '$(BOX_PRIMES_LINE)' --expect-line-start '$(BOX_PRIMES_SUMMARY_LINE)' \
	--expect-line-start '$(BOX_PRIMES_GOODBYE_LINE)' --expect-line-start '$(BOX_PRIMES_EXIT_LINE)' \
	--expect-line-start '$(BOX_FPSTATE_LINE)' --expect-line-start '$(BOX_FPSTATE_EXIT_LINE)' \
	--expect-line-start '$(BOX_SHARED_REGISTERS_LINE)' \
	--expect-line-start '$(BOX_WRITABLE_CODE_LINE)' \
	--expect-line-start '$(BOX_INTRUDER_LINE_START) $(call probe-address,$(1),__kernel_start)' \
	--expect-line-start '$(BOX_HIJACKER_LINE_START) $(call probe-address,$(1),__kernel_start)' \
	--expect-line-start '$(BOX_STACKRUNNER_LINE)' --expect-line-start '$(BOX_UNDEFINED_LINE)' \
	--expect-line-start '$(BOX_SANDBOX_HANDLE_LINE)' --expect-line-start '$(BOX_SANDBOX_KERNEL_LINE)' \
	--expect-line-start '$(BOX_SANDBOX_UNMAPPED_LINE)' --expect-line-start '$(BOX_SANDBOX_CALL_LINE)' \
	--expect-line-start '$(BOX_SANDBOX_EXIT_LINE)' --expect-line-start '$(BOX_SPINNER_LINE)' \
	--expect-line-start '$(BOX_FLOODER_LINE)' --expect-line-start '$(BOX_FLOODER_WAIT_LINE)' \
	--expect-line-start '$(BOX_LEFT_ROUND_LINE)' --expect-line-start '$(BOX_RIGHT_ROUND_LINE)' \
	--expect-line-start '$(BOX_LEFT_EXIT_LINE)' --expect-line-start '$(BOX_RIGHT_EXIT_LINE)' \
	--expect-line-start '$(BOX_TWINS_LINE)' --expect-line-start '$(BOX_TURNOVER_LINE)' \
	--expect-line-start '$(DOMAIN_GREETER_LINE)' --expect-line-start '$(DOMAIN_GREETER_END_LINE)' \
	--expect-line-start '$(DOMAIN_GREETER_OWN_LINE)' \
	--expect-line-start '$(DOMAIN_PING_LINE)' --expect-line-start '$(DOMAIN_PING_CANCEL_LINE)' \
	--expect-line-start '$(DOMAIN_PING_WAKE_LINE)' --expect-line-start '$(DOMAIN_PING_CHARGE_LINE)' \
	--expect-line-start '$(DOMAIN_PONG_READY_LINE)' \
	--expect-line-start '$(DOMAIN_PONG_LINE)' --expect-line-start '$(DOMAIN_PING_END_LINE)' \
	--expect-line-start '$(DOMAIN_PONG_END_LINE)' --expect-line-start '$(DOMAIN_CHANNELS_LINE)' \
	--expect-line-start '$(DOMAIN_WATCHER_LINE)' --expect-line-start '$(DOMAIN_OVERFLOW_END_LINE)' \
	--expect-line-start '$(DOMAIN_INDEX_END_LINE)' --expect-line-start '$(DOMAIN_RECURSION_END_LINE)' \
	--expect-line-start '$(DOMAIN_HOG_END_LINE)' --expect-line-start '$(DOMAIN_DIVER_END_LINE)' \
	--expect-line-start '$(DOMAIN_WATCHER_END_LINE)' --expect-line-start '$(DOMAIN_TURNOVER_LINE)' \
	--expect-line-start '$(DOMAIN_SPINNER_END_LINE)' --expect-line-start '$(DOMAIN_SPINNER_BESIDE_LINE)' \
	--expect-line-start '$(DOMAIN_CLIENT_LINE)' --expect-line-start '$(DOMAIN_COUNTER_FAULT_LINE)' \
	--expect-line-start '$(DOMAIN_COUNTER_END_LINE)' --expect-line-start '$(DOMAIN_CLIENT_END_LINE)' \
	--expect-line-start '$(DOMAIN_CRASHER_LAST_LINE)' --expect-line-start '$(DOMAIN_CRASHER_GAVE_UP_LINE)' \
	--expect-line-start '$(DOMAIN_SUPERVISED_LINE)' \
	--expect-line-start '$(DOMAIN_CLOCK_FIRST_LINE)' --expect-line-start '$(DOMAIN_CLOCK_ALARMS_LINE)' \
	--expect-line-start '$(DOMAIN_CLOCK_TAKEN_BACK_LINE)' --expect-line-start '$(DOMAIN_CLOCK_RETURNED_LINE)' \
	--expect-line-start '$(DOMAIN_FILLER_PASSES_LINE)' --expect-line-start '$(DOMAIN_FILLER_ALLOWANCE_LINE)' \
	--expect-line-start '$(DOMAIN_FILLER_QUEUED_LINE)' --expect-line-start '$(DOMAIN_CHECKER_LINE)' \
	--expect-line-start '$(DOMAIN_FILLER_END_LINE)' --expect-line-start '$(DOMAIN_CHECKER_FAULT_LINE)' \
	--expect-line-start '$(DOMAIN_BUFFER_FRAMES_LINE)' --expect-line-start '$(DOMAIN_BUFFER_RETURNED_LINE)' \
	--expect-line-start '$(DOMAIN_ENTROPY_FIRST_LINE)' --expect-line-start '$(DOMAIN_ENTROPY_TAKEN_BACK_LINE)' \
	--expect-line-start '$(DOMAIN_ENTROPY_FILLS_LINE)' --expect-line-start '$(DOMAIN_ENTROPY_INTERRUPTS_LINE)' \
	--expect-line-start '$(DOMAIN_ENTROPY_REFUSED_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_WINDOW_LINE)' --expect-line-start '$(DOMAIN_DISK_SIZE_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_STATUS_LINE)' \
	--expect-line-start '$(DOMAIN_SCRIBE_LINE)' --expect-line-start '$(DOMAIN_SCRIBE_REFUSED_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_SERVED_LINE)' --expect-line-start '$(DOMAIN_SCRIBE_END_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_END_LINE)' \
	--expect-line-start '$(DOMAIN_DISPLAY_MODE_LINE)' --expect-line-start '$(DOMAIN_DISPLAY_FRAME_LINE)' \
	--expect-line-start '$(DOMAIN_DISPLAY_FAULT_LINE)' --expect-line-start '$(DOMAIN_DISPLAY_SHOWN_LINE)' \
	--expect-line-start '$(DOMAIN_DISPLAY_FAULTED_LINE)' --expect-line-start '$(DOMAIN_DISPLAY_END_LINE)' \
	--expect-line-start '$(DOMAIN_PAINTER_LINE)' --expect-line-start '$(DOMAIN_PAINTER_END_LINE)' \
	--expect-line-start '$(DOMAIN_COMPOSITOR_LINE)' --expect-line-start '$(DOMAIN_COMPOSITOR_END_LINE)' \
	--expect-line-start '$(DISPLAY_LIVES_LINE)' --expect-line-start '$(DISPLAY_DETACHED_LINE)' \
	--expect-line-start '$(DISPLAY_KEPT_LINE)' \
	--expect-line-start '$(DOMAINS_UNDER_DRIVERS_LINE)' --expect-line-start '$(VIRTIO_LINE)'

# The reasons the kernel heap's hooks panic with, `earlyAllocationReason` and `exceptionReason` in
# Kernel/Core/Memory/KernelHeap.swift. test-early-allocation and test-interrupt-allocation accept
# these panics and no other.
EARLY_ALLOCATION_PANIC_REASON := allocation before the kernel heap exists
INTERRUPT_ALLOCATION_PANIC_REASON := allocation in exception context

# The line after a domain allocation survives a change of core inside the heap's guard.
EXCEPTION_MIGRATION_LINE := $(SYSTEM_NAME): heap: allocation continued on the core whose interrupt it sampled

# The other interrupt controller's machine: the same flags with a GICv3, which the kernel has no
# driver for. A later `-machine` option is merged into the earlier one.
OTHER_CONTROLLER := gic-version=3

# The reason the kernel panics with on that machine: the inventory finds no node the GICv2 driver
# can claim, so it is the same refusal as the second owner's.
OTHER_CONTROLLER_PANIC_REASON := $(SECOND_OWNER_PANIC_REASON)

# The names QEMU's exception log gives the deliberate faults: a BRK, a data abort and an
# instruction abort (QEMU 11.1.4 target/arm/helper.c, arm_log_exception, excnames[EXCP_BKPT],
# excnames[EXCP_DATA_ABORT] and excnames[EXCP_PREFETCH_ABORT]), and the interrupt the
# interrupt-allocation test panics in (excnames[EXCP_IRQ]).
TRAP_EXCEPTION_NAME := Breakpoint
IRQ_EXCEPTION_NAME := IRQ
FAULT_EXCEPTION_NAME := Data Abort
PREFETCH_EXCEPTION_NAME := Prefetch Abort

# The start of the translation line the normal boot prints, up to its first address: the text of
# `translationLineStart` in Kernel/Core/Boot/KernelMain.swift and the word that names the code.
# test-boot requires it followed by the image's `__text_start`, read from the image as the
# zeroed data's probes are, and `..<`.
TRANSLATION_LINE_START := $(SYSTEM_NAME): translation on: code

# translation-line: the start of the translation line the image $(1) must print.
translation-line = $(TRANSLATION_LINE_START) $(call probe-address,$(1),__text_start)..<

# The CPU test-boot-max boots the normal kernel on: QEMU's `max`, with every feature QEMU has, a
# physical address size above 48 bits and TGran4 = 0b0001. A later `-cpu` replaces the earlier one.
MAX_CPU := max

# The words of the zeroed data that the normal boot fills with ones before the CPU starts, so that
# its pass proves `_start` cleared them: `arch_zeroed_data_first_probe` and
# `arch_zeroed_data_last_probe` in Kernel/Arch/aarch64/Machine/cpu.S.
ZEROED_DATA_PROBES := arch_zeroed_data_first_probe arch_zeroed_data_last_probe

# What QEMU's loader device writes over each probe: eight bytes of ones.
PROBE_POISON := 0xffffffffffffffff
PROBE_POISON_BYTES := 8

# The mnemonics of every exclusive access and atomic memory instruction, as an extended regular
# expression over llvm-objdump's lower-case mnemonic, which test-boot-stub-exclusives refuses in the
# boot stub (Arm DDI 0487 M.d):
# - Load-Exclusive and Store-Exclusive in every size and as pairs, privileged or not: LDXR, LDAXR,
#   STXR, STLXR and their B and H forms, LDXP, LDAXP, STXP, STLXP, LDTXR, STTXR (C3.2.9, C3.2.10);
# - the atomic instructions (C3.2.17): compare-and-swap (CAS…), swap (SWP…), read-check-write
#   (RCW…), and the atomic operations LDADD…, LDCLR…, LDEOR…, LDSET…, LDSMAX…, LDSMIN…, LDUMAX…,
#   LDUMIN…, their floating-point and unprivileged forms, and their ST… aliases.
# With translation off every data access is to Device memory (D8.2.12.1), where the architecture
# does not guarantee an exclusive access works (B2.12.2). QEMU performs them on any memory, so only
# the disassembly can show the boot stub holds none. Swift runs only with translation on, from
# Normal memory, where they work.
EXCLUSIVE_MNEMONICS := ^((ld|st)(a|l)?t?x(r[bh]?|p)|cas[a-z]*|swp[a-z]*|rcw[a-z]*|(ld|st)t?(add|clr|eor|set|smax|smin|umax|umin|fadd|fmax|fmin|bfadd|bfmax|bfmin)[a-z]*)$$

# The boot stub's symbols: the code that runs before translation is on, `_start` and
# `arch_core_start` in Kernel/Arch/aarch64/Boot/boot.S.
BOOT_STUB_SYMBOLS := _start arch_core_start

# The boot test starts QEMU with the same binary and machine as `make run`.
export QEMU QEMU_MACHINE_FLAGS

# MARK: - Main targets

.DEFAULT_GOAL := build
.PHONY: run-graphics test-graphics graphics-kernel run-layers test-layers run-layer-viewer layer-reference
.PHONY: build run run-fresh run-display test test-quick test-kernels $(SELFTEST_KERNEL_TARGETS) debug lint help tools clean check-tools FORCE
.PHONY: test-harness test-host test-fixture test-boot test-boot-smp4 test-display test-boot-max test-panic test-hang test-trap test-fault
.PHONY: test-display-refused test-disk-departures test-short-replies test-store test-large-disk \
	test-unfit-disks test-storage-faults test-storage-limits test-storage-space test-storage-boots
.PHONY: test-storage-pieces test-large-values test-storage-recovery test-storage-trace test-storage-replay
.PHONY: test-fault-null test-fault-write test-fault-execute test-fault-overflow test-thread-overflow
.PHONY: test-core-fault
.PHONY: test-domain-kernel-trap
.PHONY: test-net test-task-switch test-stack-starvation test-console-writers test-swift-apps test-domain-stops
.PHONY: test-memory
.PHONY: test-second-owner test-other-controller test-boot-stub-exclusives
.PHONY: test-early-allocation test-interrupt-allocation test-exception-migration test-exception-paths test-hosted-seam
.PHONY: test-build-system test-breakages build-host-tests concurrency picolibc

# build: builds the kernel ELF, $(BUILD_DIR)/kernel.elf.
build: $(KERNEL)

# Keep the firmware build independent of the direct kernel graph.
.PHONY: image run-uefi run-keyboard test-keyboard test-uefi test-uefi-direct efi-kernel test-uefi-kernel test-uefi-memory

# efi-kernel: build the real kernel that requires the firmware memory map.
efi-kernel:
	@$(MAKE) --no-print-directory build BUILD_DIR=build/efi-kernel VARIANT_DEFINES=-DEFI_KERNEL

# image: writes a new build/uefi/someOS.img containing the loader and the persistent kernel.
image: efi-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# run-uefi: boots a fresh disk to the interactive serial console. Type shutdown to exit.
run-uefi: efi-kernel
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

# run-keyboard: boots the graphical terminal with a serial mirror. Override RESOLUTION=1280x720.
run-keyboard: efi-kernel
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
test-uefi-kernel test-uefi-memory: efi-kernel
	@$(MAKE) --no-print-directory build BUILD_DIR=build/efi-test VARIANT_DEFINES="-DEFI_KERNEL -DEFI_TEST"
	@$(MAKE) --no-print-directory -f Loader/Makefile TOOLCHAIN="$(TOOLCHAIN)" $@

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

# The kernel `make run-display` boots: built with DISPLAY_WATCHED, so the display's frame stays on
# the screen long enough to look at.
RUN_DISPLAY_DIR = $(BUILD_DIR)/run-display

# run-display: boots like `run`, on the same disk, with QEMU's screen in a window and a kernel that
# keeps the display's Swift logo on it for thirty seconds instead of one, time to resize the window,
# which shows the whole screen only after that. The window closes when the kernel powers off.
run-display:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(RUN_DISPLAY_DIR) VARIANT_DEFINES=-DDISPLAY_WATCHED
	python3 -I $(DISK_IMAGE_TOOL) keep $(RUN_DISK_IMAGE) $(DISK_SIZE)
	$(QEMU) $(call with-disk-image,$(call with-window,$(QEMU_MACHINE_FLAGS)),$(RUN_DISK_IMAGE)) -serial stdio \
		-kernel $(RUN_DISPLAY_DIR)/kernel.elf

# MARK: - Self-test kernels

# The self-test kernels: each is built in $(BUILD_DIR)/selftest-<name> with its own compile-time
# conditions, below, and booted by its test, test-<name>.
SELFTEST_KERNELS := net panic hang trap fault fault-null fault-write fault-execute fault-overflow core-fault thread-overflow domain-kernel-trap stack-starvation console-writers swift-apps domain-stops task-switch second-owner early-allocation interrupt-allocation exception-migration disk-departures short-replies storage-faults storage-limits storage-space large-values storage-recovery storage-replay
SELFTEST_KERNEL_DEFINES_net := -DSELFTEST_NET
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

# Default to eight concurrent self-test builds. Each build uses
# `-j1` because whole-module compilation of Core already occupies a core.
TEST_JOBS ?= 8

# The targets that build one self-test kernel each.
SELFTEST_KERNEL_TARGETS := $(addprefix selftest-kernel-,$(SELFTEST_KERNELS))

# selftest-kernel-<name>: builds the self-test kernel <name> in $(BUILD_DIR)/selftest-<name>.
$(SELFTEST_KERNEL_TARGETS): selftest-kernel-%:
	@$(MAKE) -j1 --no-print-directory build BUILD_DIR=$(BUILD_DIR)/selftest-$* \
		SELFTEST_DEFINES='$(SELFTEST_KERNEL_DEFINES_$*)'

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
	$(HOST_TESTS) --filter 'RasterTextTests|KeyboardLayoutTests|ConsoleLineTests'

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
	@$(MAKE) --no-print-directory test-store-images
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
	@$(MAKE) --no-print-directory test-display-refused
	@$(MAKE) --no-print-directory test-disk-departures
	@$(MAKE) --no-print-directory test-net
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
	@$(MAKE) --no-print-directory test-stack-starvation
	@$(MAKE) --no-print-directory test-console-writers
	@$(MAKE) --no-print-directory test-swift-apps
	@$(MAKE) --no-print-directory test-domain-stops
	@$(MAKE) --no-print-directory test-memory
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
	$(SWIFT_FORMAT) lint --strict --configuration .swift-format -r Kernel Libraries Protocols Domains Tests Loader Programs/swift Tools/LayerViewer \
		Package.swift
	sh $(SOURCE_CHECKS)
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
# validator and the deliberate breakage tool without starting a guest.
test-harness: test-selection
	sh $(HARNESS_SELF_TEST) $(BUILD_DIR)/harness-self-test
	python3 -I $(BREAKAGES_TEST)
	python3 -I Tests/Boot/unfit-disk-test.py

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

# test-store-images: has the store library write stores of up to 1 TiB to sparse disk images, and
# reads them with a decoder that shares no code with it.
test-store-images: check-tools
	@rm -rf $(STORE_IMAGES)
	@mkdir -p $(STORE_IMAGES)
	SOMEOS_STORE_IMAGES=$(abspath $(STORE_IMAGES)) $(HOST_TESTS) --filter StoreImageTests
	sh $(STORE_IMAGES_CHECK) $(STORE_READER) $(STORE_IMAGES)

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
DISPLAY_BIRD := Domains/Painter/SwiftBird.swift

# with-monitor: the machine flags $(1) with QEMU's monitor on the socket $(2), for a test to send it
# commands, instead of none.
with-monitor = $(subst -monitor none,-monitor unix:$(2)$(comma)server=on$(comma)wait=off,$(1))

GRAPHICS_DIR = $(BUILD_DIR)/graphics
GRAPHICS_KERNEL = $(GRAPHICS_DIR)/kernel.elf

# graphics-kernel: builds the standalone graphics profile.
graphics-kernel:
	@$(MAKE) --no-print-directory build BUILD_DIR=$(GRAPHICS_DIR) VARIANT_DEFINES=-DGRAPHICS_DEMO

# Keep interactive serial I/O in the terminal's foreground process group for both windowed demos.
# run-graphics: shows the graphics samples for thirty seconds on a disposable machine.
run-graphics: graphics-kernel
	timeout --foreground -k 2 60 $(QEMU) $(call with-window,$(QEMU_MACHINE_FLAGS)) -serial stdio \
		-kernel $(GRAPHICS_KERNEL) -append graphics=watch

# run-layers: holds the overlapping postcards in a QEMU window for thirty seconds.
run-layers: graphics-kernel
	timeout --foreground -k 2 60 $(QEMU) $(call with-window,$(QEMU_MACHINE_FLAGS)) -serial stdio \
		-kernel $(GRAPHICS_KERNEL) -append graphics=watch-layers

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
	python3 -I Tests/Network/wire.py "$(QEMU)" $(BUILD_DIR)/selftest-net/kernel.elf \
		$(call preemption-point,$(BUILD_DIR)/selftest-net/kernel.elf) $(QEMU_MACHINE_FLAGS)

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

# The stack-starvation self-test's lines (Kernel/Core/Boot/StarvationDemonstration.swift): each typed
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

# test-console-writers: checks that one drain of a full console channel wakes both waiting writers.
test-console-writers:
	@$(MAKE) --no-print-directory selftest-kernel-console-writers
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		--expect-line-start '$(CONSOLE_DRAIN_LINE)' --expect-line-start '$(CONSOLE_STOP_LINE)' \
		$(BUILD_DIR)/selftest-console-writers/kernel.elf $(BUILD_DIR)/boot-test/console-writers
	sh $(EXCEPTION_LOG_CHECK) --expect power-off \
		$(call demonstrations-log-flags,$(BUILD_DIR)/selftest-console-writers/kernel.elf) \
		$(BUILD_DIR)/boot-test/console-writers/qemu.log

# The host test of the Swift programs' output, compiled from the runtime's own source for macOS. Without
# -fno-builtin, the compiler may turn the test's own printf into a call of the runtime's putchar.
SWIFT_OUTPUT_TEST := $(BUILD_DIR)/swift-output-test
SWIFT_OUTPUT_TEST_SOURCES := Tests/Programs/swift-output-test.c Programs/swift/runtime/output.c
SWIFT_OUTPUT_TEST_FLAGS = -isysroot $(MACOS_SDK) -std=c11 -fno-builtin -O1 -g -fsanitize=address,undefined \
	-Wall -Wextra -Werror -I Programs/swift/runtime

# The line `version` prints, read from the source it is compiled with.
SWIFT_VERSION_BANNER = $(SYSTEM_NAME) $(shell sed -n 's/^ *public static let version: StaticString = "\(.*\)"$$/\1/p' Kernel/someOS/SystemIdentity.swift)

# The numbers of that version, without its suffix: what `ProcessInfo.operatingSystemVersion` holds. Read
# apart from the programs' own reading, so that one cannot vouch for the other.
# Each component keeps at least one digit when leading zeros are stripped.
SWIFT_VERSION_NUMBERS = $(shell sed -En 's/^ *public static let version: StaticString = "0*([0-9]+)\.0*([0-9]+)\.0*([0-9]+).*"$$/\1.\2.\3/p' Kernel/someOS/SystemIdentity.swift)

# test-swift-apps: checks what Swift programs print. First the runtime's output on the host: each request's
# length, and every kind of failure. Then the programs' linked images, and which of them may allocate.
# Then a boot that runs them in boxes with a console, without one, stopped while they wait for room, out
# of memory and after a wrong `free`, twice, comparing every byte.
test-swift-apps:
	@mkdir -p $(BUILD_DIR)
	$(CLANG) $(SWIFT_OUTPUT_TEST_FLAGS) -o $(SWIFT_OUTPUT_TEST) $(SWIFT_OUTPUT_TEST_SOURCES)
	$(SWIFT_OUTPUT_TEST) '$(SWIFT_VERSION_BANNER)'
	@$(MAKE) --no-print-directory selftest-kernel-swift-apps
	python3 -I Tests/Programs/check-swift-programs.py \
		$(patsubst $(PROGRAM_DIR)/%,$(BUILD_DIR)/selftest-swift-apps/programs/%,$(SWIFT_PROGRAM_IMAGES))
	sh $(BOOT_TEST) --expect pass --timeout $(BOOT_TIMEOUT_SECONDS) \
		$(call swift-apps-round-arguments,1) $(call swift-apps-round-arguments,2) \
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
		--expect-line-start '$(STOPS_ENTROPY_LINE)' --expect-line-start '$(STOPS_ENTROPY_WAIT_LINE)' \
		--expect-line-start '$(STOPS_RESTART_LINE)' --expect-line-start '$(STOPS_ASKED_LINE)' \
		--expect-line-start '$(STOPS_ASKED_WAIT_LINE)' --expect-line-start '$(STOPS_CONSOLE_LINE)' \
		$(BUILD_DIR)/selftest-domain-stops/kernel.elf $(BUILD_DIR)/boot-test/domain-stops
	sh $(EXCEPTION_LOG_CHECK) --expect power-off --interrupts $(TICK_INTERRUPTS) \
		--domain-faults "$$(sed -n 's/^$(STOPS_FAULTS_LINE) //p' $(BUILD_DIR)/boot-test/domain-stops/serial.log)" \
		$(call preemption-point,$(BUILD_DIR)/selftest-domain-stops/kernel.elf) \
		$(BUILD_DIR)/boot-test/domain-stops/qemu.log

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

# test-hosted-seam: checks invariant 15, that everything above `Arch` builds for the hosted
# application: builds Support, Platform, Drivers, someOS, the protocols, the domains and Core for macOS, as
# Embedded Swift with the kernel's flags, against the stub Arch in Kernel/Arch/host-stub, which
# declares the machine's interface and runs nothing. Objects only: nothing is linked or run. The
# SDK is the one `xcrun` names.
test-hosted-seam: | check-tools
	sh $(HOSTED_SEAM_CHECK) $(SWIFTC) "$$(xcrun --show-sdk-path)" $(BUILD_DIR)/hosted-seam '$(SWIFT_LIBRARIES)' '$(PROTOCOLS)' $(DOMAINS)

# test-build-system: checks the build's own rules in a scratch copy of the tree: rebuilds after a
# deleted source or a changed flag, nothing to do when nothing changed, and `clean`'s refusals.
# Not part of `test`: it builds the kernel several times.
test-build-system:
	sh $(BUILD_SYSTEM_TEST)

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

# picolibc: builds the C library the programs in Programs/standard link; every kernel build does.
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
		$(CONCURRENCY_LIBRARY) $(CONCURRENCY_MODULE) Makefile FORCE | check-tools
	@$$(BUILD_STEP) sh $(DOMAIN_CHECK) --imports '_Concurrency' $(SWIFTC) $(call swift-library-sources,$(1)) -- \
		$(SWIFTC) $(SWIFT_FLAGS) $(SWIFT_LIBRARY_SEARCH_PATHS) -module-name $(1) -emit-module -emit-module-path $$@ \
		$(call swift-library-sources,$(1))
endef
$(foreach library,$(SWIFT_LIBRARIES),$(eval $(call swift-library-rule,$(library))))

# Each protocol: its sources must pass the domain rules, importing someOS and the libraries alone,
# then compile in the kernel's package, so that its messages may carry capabilities.
define protocol-rule
$(PROTOCOL_MODULE_DIR)/$(1).swiftmodule: $(sort $(wildcard Protocols/$(1)/*.swift)) $(SOMEOS_MODULE) \
		$(SWIFT_LIBRARY_MODULES) $(DOMAIN_CHECK) $(CONCURRENCY_MODULE) Makefile FORCE | check-tools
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

domain-sources = $(sort $(wildcard Domains/$(1)/*.swift)) $(if $(filter Terminal GraphicsDemo,$(1)),$(CONSOLE_BITMAP))

# Each domain: its sources must pass the domain rules, importing someOS, the protocols and the
# libraries alone, then compile without the kernel's package name. One step does both, so a refused source never
# leaves a module behind.
define domain-rule
$(DOMAIN_MODULE_DIR)/$(1).swiftmodule: $(call domain-sources,$(1)) $(SOMEOS_MODULE) $(PROTOCOL_MODULES) \
		$(SWIFT_LIBRARY_MODULES) $(DOMAIN_CHECK) $(CONCURRENCY_MODULE) Makefile FORCE | check-tools
	@$$(BUILD_STEP) sh $(DOMAIN_CHECK) --imports '$(SWIFT_LIBRARIES) $(PROTOCOLS)' $(SWIFTC) $(call domain-sources,$(1)) -- \
		$(SWIFTC) $(SWIFT_FLAGS) $(DOMAIN_SEARCH_PATHS) -module-name $(1) -emit-module -emit-module-path $$@ \
		$(call domain-sources,$(1))
endef
$(foreach domain,$(DOMAINS),$(eval $(call domain-rule,$(domain))))

# Embedded Swift generates the code of every imported module here, the domains' included.
$(CORE_OBJECT): $(CORE_SOURCES) $(LIBRARY_MODULES) $(SWIFT_LIBRARY_MODULES) $(PROTOCOL_MODULES) $(DOMAIN_MODULES) $(CONCURRENCY_LIBRARY) $(CONCURRENCY_MODULE) \
		Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) $(CORE_SEARCH_PATHS) $(KERNEL_PACKAGE_FLAGS) -module-name Core -c -o $@ \
		$(CORE_SOURCES)

# One object per assembly file, in a tree that mirrors the sources.
$(BUILD_DIR)/objects/%.o: %.S $(ASSEMBLY_HEADERS) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(ASSEMBLY_FLAGS) -c -o $@ $<

# The programs the bundle carries (Kernel/Arch/aarch64/Box/bundle.S): each assembled or compiled
# from `Programs/`, and linked at the start of a box's region by `Programs/box.ld` into an ELF
# executable, which the kernel's loader reads (Kernel/Support/Box/ELFImage.swift).
$(PROGRAM_DIR)/%.o: Programs/%.S $(PROGRAM_HEADERS) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) -target $(TARGET) -g -I $(PROGRAM_INCLUDE_DIR) -c -o $@ $<

$(PROGRAM_DIR)/%.o: Programs/%.c $(PROGRAM_HEADERS) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(PROGRAM_C_FLAGS) -c -o $@ $<

$(ASSEMBLY_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/%.o $(PROGRAM_LINKER_SCRIPT) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $<

# Compile each Swift application in isolation, with no kernel module search paths.
$(SWIFT_PROGRAM_OBJECTS): $(PROGRAM_DIR)/%.o: Programs/swift/%.swift $(SWIFT_PROGRAM_SUPPORT) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name Application -c -o $@ $< $(SWIFT_PROGRAM_SUPPORT)

$(SWIFT_RUNTIME_OBJECTS): $(PROGRAM_DIR)/%.o: Programs/%.c $(SWIFT_RUNTIME_HEADERS) $(PROGRAM_HEADERS) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(PROGRAM_C_FLAGS) -c -o $@ $<

$(SWIFT_HEAP_OBJECT): $(SWIFT_HEAP_SOURCES) $(SWIFT_HEAP_HEADER) $(PROGRAM_HEADERS) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name ApplicationHeap -Xcc -I$(PROGRAM_INCLUDE_DIR) \
		-import-objc-header $(SWIFT_HEAP_HEADER) -c -o $@ $(SWIFT_HEAP_SOURCES)

# Keep only the Embedded Swift routines reached by the program's entry point. One that is kept and needs
# what the runtime lacks, the seed of a Dictionary's hashes for example, fails the link, by name.
$(SWIFT_PROGRAM_IMAGES): PROGRAM_LINK_FLAGS += --gc-sections
$(SWIFT_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/%.o $(SWIFT_PROGRAM_LIBRARY) $(PROGRAM_LINKER_SCRIPT) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $< $(SWIFT_PROGRAM_LIBRARY)

$(C_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/%.o $(PROGRAM_RUNTIME_OBJECTS) $(PROGRAM_LINKER_SCRIPT) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $< $(PROGRAM_RUNTIME_OBJECTS)

$(LIBC_PORT_OBJECTS): $(PROGRAM_DIR)/libc/%.o: $(LIBC_PORT_DIR)/%.c $(LIBC_PORT_HEADERS) $(PROGRAM_HEADERS) \
	$(PICOLIBC_LIBRARY) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(STANDARD_C_FLAGS) -c -o $@ $<

$(STANDARD_PROGRAM_OBJECTS): $(PROGRAM_DIR)/standard/%.o: Programs/standard/%.c $(PICOLIBC_LIBRARY) Makefile FORCE \
	| check-tools
	@$(BUILD_STEP) $(CLANG) $(STANDARD_C_FLAGS) -c -o $@ $<

$(STANDARD_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/standard/%.o $(LIBC_PORT_OBJECTS) $(PICOLIBC_LIBRARY) \
	$(PROGRAM_LINKER_SCRIPT) Makefile FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $< $(LIBC_PORT_OBJECTS) $(PICOLIBC_LIBRARY)

# picolibc: one step, recorded beside the library, rerun when the archive, the script or the
# toolchain changes, or a header it installed is gone or changed (PICOLIBC_STEP_MODE). The archive is a prerequisite only once it exists, as the Swift one is, so a
# missing one is named here, with CMake, which only this step runs.
$(PICOLIBC_LIBRARY): $(wildcard $(PICOLIBC_ARCHIVE)) $(PICOLIBC_SCRIPT) FORCE | check-tools
	@if [ ! -f $(PICOLIBC_ARCHIVE) ]; then \
		echo "error: $(PICOLIBC_ARCHIVE) is missing; download it from $(PICOLIBC_URL) (3.2 MB)" >&2; \
		exit 1; \
	fi
	@if ! command -v $(CMAKE) > /dev/null; then \
		echo "error: $(CMAKE) not found. Install CMake, or point CMAKE at it: make CMAKE=/path/to/cmake" >&2; \
		exit 1; \
	fi
	@bash Tools/build-step.sh "$@" $(PICOLIBC_STEP_MODE) $(filter-out FORCE,$^) -- \
		bash $(PICOLIBC_SCRIPT) $(PICOLIBC_ARCHIVE) $(PICOLIBC_SOURCE_DIR) $(TOOLCHAIN_BIN) $(CMAKE) $(PICOLIBC_DIR)

# heapedge is linked with a second script, which adds its `.edge` section to box.ld's layout.
$(PROGRAM_DIR)/heapedge.elf: Programs/heapedge.ld
$(PROGRAM_DIR)/heapedge.elf: PROGRAM_LINK_FLAGS += -T Programs/heapedge.ld

# A bundled program without a source fails the build, even with an image left from an earlier one.
$(SOURCELESS_PROGRAM_IMAGES): FORCE
	@echo "error: the bundled program $(basename $(notdir $@)) has no source in Programs/" >&2
	@exit 1

# The bundle's list, rewritten only when the list changed.
$(BUNDLE_LIST): Makefile FORCE | check-tools
	@$(BUILD_STEP) sh -c 'printf "%s\n" "$$1" > "$$2"' bundle-list '$(BUNDLE_LIST_TEXT)' $@

$(BUNDLED_IMAGES): $(PROGRAM_DIR)/bundled/%.elf: $(PROGRAM_DIR)/%.elf Makefile FORCE | check-tools
	@$(BUILD_STEP) $(LLVM_OBJCOPY) --strip-all $< $@

# The bundle's object finds the programs' bytes through the include path.
$(BUNDLE_OBJECT): $(BUNDLED_IMAGES) $(BUNDLE_LIST)

# A program's object is an intermediate of a chain of pattern rules, which make would delete.
.SECONDARY: $(PROGRAM_OBJECTS)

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
