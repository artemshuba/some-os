# The embedded programs: the list the kernel's bundle carries, where each program's source is, how
# each kind is compiled and linked, and the stripped copies and generated list the bundle includes.
#
# Included by the root Makefile in its "Sources and output" section, after the kernel's module paths and
# before the flags: ASSEMBLY_FLAGS reads PROGRAM_DIR when it is defined, and the kernel's rules use
# BUNDLE_OBJECT. The root Makefile sets the default goal, so the rules here are not the first goal.
# Every rule here lists this file beside the Makefile, so a change to a flag or a list here reruns the
# steps that read it.

# MARK: - Programs and their outputs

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

# MARK: - Rules

# The programs the bundle carries (Kernel/Arch/aarch64/Box/bundle.S): each assembled or compiled
# from `Programs/`, and linked at the start of a box's region by `Programs/box.ld` into an ELF
# executable, which the kernel's loader reads (Kernel/Support/Box/ELFImage.swift).
$(PROGRAM_DIR)/%.o: Programs/%.S $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) -target $(TARGET) -g -I $(PROGRAM_INCLUDE_DIR) -c -o $@ $<

$(PROGRAM_DIR)/%.o: Programs/%.c $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(PROGRAM_C_FLAGS) -c -o $@ $<

$(ASSEMBLY_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/%.o $(PROGRAM_LINKER_SCRIPT) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $<

# Compile each Swift application in isolation, with no kernel module search paths.
$(SWIFT_PROGRAM_OBJECTS): $(PROGRAM_DIR)/%.o: Programs/swift/%.swift $(SWIFT_PROGRAM_SUPPORT) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name Application -c -o $@ $< $(SWIFT_PROGRAM_SUPPORT)

$(SWIFT_RUNTIME_OBJECTS): $(PROGRAM_DIR)/%.o: Programs/%.c $(SWIFT_RUNTIME_HEADERS) $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(PROGRAM_C_FLAGS) -c -o $@ $<

$(SWIFT_HEAP_OBJECT): $(SWIFT_HEAP_SOURCES) $(SWIFT_HEAP_HEADER) $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name ApplicationHeap -Xcc -I$(PROGRAM_INCLUDE_DIR) \
		-import-objc-header $(SWIFT_HEAP_HEADER) -c -o $@ $(SWIFT_HEAP_SOURCES)

# Keep only the Embedded Swift routines reached by the program's entry point. One that is kept and needs
# what the runtime lacks, the seed of a Dictionary's hashes for example, fails the link, by name.
$(SWIFT_PROGRAM_IMAGES): PROGRAM_LINK_FLAGS += --gc-sections
$(SWIFT_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/%.o $(SWIFT_PROGRAM_LIBRARY) $(PROGRAM_LINKER_SCRIPT) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $< $(SWIFT_PROGRAM_LIBRARY)

$(C_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/%.o $(PROGRAM_RUNTIME_OBJECTS) $(PROGRAM_LINKER_SCRIPT) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $< $(PROGRAM_RUNTIME_OBJECTS)

$(LIBC_PORT_OBJECTS): $(PROGRAM_DIR)/libc/%.o: $(LIBC_PORT_DIR)/%.c $(LIBC_PORT_HEADERS) $(PROGRAM_HEADERS) \
	$(PICOLIBC_LIBRARY) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(STANDARD_C_FLAGS) -c -o $@ $<

$(STANDARD_PROGRAM_OBJECTS): $(PROGRAM_DIR)/standard/%.o: Programs/standard/%.c $(PICOLIBC_LIBRARY) Makefile mk/programs.mk FORCE \
	| check-tools
	@$(BUILD_STEP) $(CLANG) $(STANDARD_C_FLAGS) -c -o $@ $<

$(STANDARD_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/standard/%.o $(LIBC_PORT_OBJECTS) $(PICOLIBC_LIBRARY) \
	$(PROGRAM_LINKER_SCRIPT) Makefile mk/programs.mk FORCE | check-tools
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
$(BUNDLE_LIST): Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) sh -c 'printf "%s\n" "$$1" > "$$2"' bundle-list '$(BUNDLE_LIST_TEXT)' $@

$(BUNDLED_IMAGES): $(PROGRAM_DIR)/bundled/%.elf: $(PROGRAM_DIR)/%.elf Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(LLVM_OBJCOPY) --strip-all $< $@

# The bundle's object finds the programs' bytes through the include path.
$(BUNDLE_OBJECT): $(BUNDLED_IMAGES) $(BUNDLE_LIST)

# A program's object is an intermediate of a chain of pattern rules, which make would delete.
.SECONDARY: $(PROGRAM_OBJECTS)
