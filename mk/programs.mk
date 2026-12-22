# The embedded programs: the inventory of every program the kernel can carry, the profile that picks the
# programs of each kind of kernel, how each runtime's programs are compiled and linked, and the stripped
# copies and generated list the bundle includes.
#
# Included by the root Makefile in its "Sources and output" section, after the kernel's module paths and
# before the flags: ASSEMBLY_FLAGS reads PROGRAM_DIR when it is defined, and the kernel's rules use
# BUNDLE_OBJECT. The root Makefile sets the default goal, so the rules here are not the first goal.
# Every rule here lists this file beside the Makefile, so a change to a flag or a list here reruns the
# steps that read it.

# MARK: - Inventory

# Every program the kernel can carry, declared once:
#
#     $(call program,ID,name,runtime,source,groups,extra linker scripts)
#
# - ID: the raw value of the program's `BundledProgram` case in both architectures (Kernel/Arch/*/Box/), a
#   decimal UInt64 with no leading zero. The IDs rise in the order of the declarations, which is the order
#   of the bundle's table, and may skip numbers: a removed program's ID goes to PROGRAM_RETIRED_IDS and is
#   never given again, and no other program's ID changes.
# - name: one word, the program's name in the bundle and its case's name.
# - runtime: one of PROGRAM_RUNTIMES. `asm` is assembled alone; `c` is freestanding C, started by
#   Runtime/C/; `picolibc` is C on the C library and its port, Runtime/Picolibc/; `swift` is Embedded
#   Swift on the Swift programs' runtime, Runtime/Swift/. All of them follow the ABI in Runtime/ABI/.
# - source: the program's one source, from the repository root; no two programs share one. A command
#   the system ships is in Commands/<Name>/, and a program only tests run in Tests/Guest/Programs/,
#   in the folder of what it tests.
# - groups: one or more of PROGRAM_GROUPS; a profile carries the programs of its groups (Profiles, below).
# - extra linker scripts: scripts linked after the runtime's own, in that order, each also a prerequisite.
#
# A declaration that breaks one of these rules stops make. A source or script that is missing fails the
# build of the program's image instead, even with an image left from an earlier build, so that `clean`
# still runs. BundleListTests compares the declarations with both enums and the program folders.
#
# Session permissions in System/Sessions/ShellRights.swift determine which program the
# interpreter may request. The bundle records availability independently of that decision.
PROGRAM_RUNTIMES := asm c picolibc swift
PROGRAM_GROUPS := direct commands efi-probe swift-apps
PROGRAM_IDS :=
PROGRAM_NAMES :=
PROGRAM_SOURCES :=

# The IDs of the programs removed from the inventory, in no order. No declaration may take one again.
PROGRAM_RETIRED_IDS :=

# The largest ID, the largest UInt64: a `BundledProgram` raw value and a row's first word.
PROGRAM_LARGEST_ID := 18446744073709551615

# Stops make: the declaration of program $(2) breaks the rule $(1).
program-error = $(error mk/programs.mk: program $(strip $(2)): $(1))

# The word $(1) as its digits, each a word, so that `words` counts them; and the word without its digits.
decimal-digits = $(subst 9,9 ,$(subst 8,8 ,$(subst 7,7 ,$(subst 6,6 ,$(subst 5,5 ,$(decimal-digits-0-4))))))
decimal-digits-0-4 = $(subst 4,4 ,$(subst 3,3 ,$(subst 2,2 ,$(subst 1,1 ,$(subst 0,0 ,$(strip $(1)))))))
non-digits = $(subst 9,,$(subst 8,,$(subst 7,,$(subst 6,,$(subst 5,,$(non-digits-0-4))))))
non-digits-0-4 = $(subst 4,,$(subst 3,,$(subst 2,,$(subst 1,,$(subst 0,,$(strip $(1)))))))

# Nothing when $(1) is one word of digits without a leading zero, as 0 and 16 are; otherwise `not`.
not-decimal = $(strip $(if $(filter 1,$(words $(1))),$(if $(call non-digits,$(1)),not, \
	$(if $(filter-out 0,$(filter 0%,$(strip $(1)))),not)),not))

# `less` when the decimal $(1) is below the decimal $(2): it has fewer digits, or as many and sorts first.
decimal-less = $(strip $(if $(filter $(words $(call decimal-digits,$(1))),$(words $(call decimal-digits,$(2)))), \
	$(if $(filter $(1),$(2)),,$(if $(filter $(1),$(firstword $(sort $(1) $(2)))),less)), \
	$(if $(word $(words $(call decimal-digits,$(2))),$(call decimal-digits,$(1))),,less)))

$(foreach id,$(PROGRAM_RETIRED_IDS),$(if $(call not-decimal,$(id)), \
	$(error mk/programs.mk: the retired ID '$(id)' is not a decimal number without a leading zero)))

# Checks one declaration, the arguments of `program`, and records it as PROGRAM_<field>_<name>.
program = $(strip \
	$(if $(filter 1,$(words $(2))),,$(call program-error,a name is one word,$(2))) \
	$(if $(filter $(2),$(PROGRAM_NAMES)),$(call program-error,its name is declared twice,$(2))) \
	$(if $(call not-decimal,$(1)), \
		$(call program-error,ID '$(strip $(1))' is not a decimal number without a leading zero,$(2))) \
	$(if $(call decimal-less,$(PROGRAM_LARGEST_ID),$(strip $(1))), \
		$(call program-error,ID $(strip $(1)) is above the largest UInt64,$(2))) \
	$(if $(filter $(strip $(1)),$(PROGRAM_IDS)), \
		$(call program-error,ID $(strip $(1)) is another program's,$(2))) \
	$(if $(filter $(strip $(1)),$(PROGRAM_RETIRED_IDS)), \
		$(call program-error,ID $(strip $(1)) was a removed program's,$(2))) \
	$(if $(PROGRAM_IDS),$(if $(call decimal-less,$(lastword $(PROGRAM_IDS)),$(strip $(1))),, \
		$(call program-error,ID $(strip $(1)) is not above $(lastword $(PROGRAM_IDS)) of the program before it,$(2)))) \
	$(if $(filter $(PROGRAM_RUNTIMES),$(3)),, \
		$(call program-error,runtime '$(strip $(3))' is not one of $(PROGRAM_RUNTIMES),$(2))) \
	$(if $(filter 1,$(words $(3))),,$(call program-error,it has one runtime,$(2))) \
	$(if $(filter 1,$(words $(4))),,$(call program-error,it has one source,$(2))) \
	$(if $(filter $(strip $(4)),$(PROGRAM_SOURCES)), \
		$(call program-error,$(strip $(4)) is another program's source,$(2))) \
	$(if $(strip $(5)),,$(call program-error,it is in no group,$(2))) \
	$(if $(filter-out $(PROGRAM_GROUPS),$(5)), \
		$(call program-error,group '$(filter-out $(PROGRAM_GROUPS),$(5))' is not one of $(PROGRAM_GROUPS),$(2))) \
	$(eval PROGRAM_IDS += $(strip $(1))) \
	$(eval PROGRAM_NAMES += $(strip $(2))) \
	$(eval PROGRAM_SOURCES += $(strip $(4))) \
	$(eval PROGRAM_ID_$(strip $(2)) := $(strip $(1))) \
	$(eval PROGRAM_RUNTIME_$(strip $(2)) := $(strip $(3))) \
	$(eval PROGRAM_SOURCE_$(strip $(2)) := $(strip $(4))) \
	$(eval PROGRAM_GROUPS_$(strip $(2)) := $(strip $(5))) \
	$(eval PROGRAM_EXTRA_SCRIPTS_$(strip $(2)) := $(strip $(6))))

#              id,name,runtime,source,groups,extra linker scripts
$(call program,0,first,asm,Tests/Guest/Programs/Runtime/first.S,direct,)
$(call program,1,intruder,asm,Tests/Guest/Programs/Isolation/intruder.S,direct,)
$(call program,2,hijacker,asm,Tests/Guest/Programs/Isolation/hijacker.S,direct,)
$(call program,3,stackrunner,asm,Tests/Guest/Programs/Isolation/stackrunner.S,direct,)
$(call program,4,undefined,asm,Tests/Guest/Programs/Isolation/undefined.S,direct,)
$(call program,5,sandbox,asm,Tests/Guest/Programs/Isolation/sandbox.S,direct,)
$(call program,6,spinner,asm,Tests/Guest/Programs/Scheduling/spinner.S,direct,)
$(call program,7,twin,asm,Tests/Guest/Programs/Scheduling/twin.S,direct,)
$(call program,8,hello,c,Tests/Guest/Programs/Runtime/hello.c,direct efi-probe,)
$(call program,9,grower,c,Tests/Guest/Programs/Memory/grower.c,direct,)
$(call program,10,writablecode,asm,Tests/Guest/Programs/Isolation/writablecode.S,direct,)
$(call program,11,recycler,c,Tests/Guest/Programs/Memory/recycler.c,direct,)
$(call program,12,primes,picolibc,Tests/Guest/Programs/Runtime/primes.c,direct,)
$(call program,13,fpstate,c,Tests/Guest/Programs/Scheduling/fpstate.c,direct,)
$(call program,14,heapedge,c,Tests/Guest/Programs/Memory/heapedge.c,direct,Tests/Guest/Programs/Memory/heapedge.ld)
$(call program,15,flooder,c,Tests/Guest/Programs/Scheduling/flooder.c,direct,)
$(call program,16,version,swift,Commands/Version/Version.swift,commands swift-apps,)
$(call program,17,printer,swift,Tests/Guest/Programs/Runtime/printer.swift,swift-apps,)
$(call program,18,longline,swift,Tests/Guest/Programs/Runtime/longline.swift,swift-apps,)
$(call program,19,statistics,swift,Tests/Guest/Programs/Runtime/statistics.swift,swift-apps,)
$(call program,20,objects,swift,Tests/Guest/Programs/Runtime/objects.swift,swift-apps,)
$(call program,21,copies,swift,Tests/Guest/Programs/Runtime/copies.swift,swift-apps,)
$(call program,22,exhaustion,swift,Tests/Guest/Programs/Runtime/exhaustion.swift,swift-apps,)
$(call program,23,doublefree,swift,Tests/Guest/Programs/Runtime/doublefree.swift,swift-apps,)
$(call program,24,identity,swift,Tests/Guest/Programs/Runtime/identity.swift,swift-apps,)
$(call program,25,greet,swift,Commands/Greet/Greet.swift,commands swift-apps,)
$(call program,26,arguments,swift,Tests/Guest/Programs/Runtime/arguments.swift,swift-apps,)
$(call program,27,vector,asm,Tests/Guest/Programs/Runtime/vector.S,swift-apps,)
$(call program,28,reader,swift,Tests/Guest/Programs/Runtime/reader.swift,swift-apps,)
$(call program,29,taker,asm,Tests/Guest/Programs/Runtime/taker.S,swift-apps,)
$(call program,30,pipeend,c,Tests/Guest/Programs/Runtime/pipeend.c,swift-apps,)
$(call program,31,count,swift,Commands/Count/Count.swift,commands swift-apps,)

# MARK: - Profiles

# The groups of programs each kind of kernel carries. A profile with no group is declared empty, which a
# misspelt profile is not: that stops make.
PROGRAM_PROFILES := direct product efi-test swift-apps empty
PROGRAM_PROFILE_GROUPS_direct := direct
PROGRAM_PROFILE_GROUPS_product := commands
PROGRAM_PROFILE_GROUPS_efi-test := commands efi-probe
PROGRAM_PROFILE_GROUPS_swift-apps := direct swift-apps
PROGRAM_PROFILE_GROUPS_empty :=

$(foreach profile,$(PROGRAM_PROFILES),$(if $(filter undefined,$(origin PROGRAM_PROFILE_GROUPS_$(profile))), \
	$(error mk/programs.mk: profile $(profile) declares no groups, not even none)))
$(foreach profile,$(PROGRAM_PROFILES),$(if $(filter-out $(PROGRAM_GROUPS),$(PROGRAM_PROFILE_GROUPS_$(profile))), \
	$(error mk/programs.mk: profile $(profile) names a group that is not one of $(PROGRAM_GROUPS))))

# The profile each kernel variant (VARIANT_DEFINES, its defines joined by +) is pinned to. A kernel with
# no variant, as every self-test kernel is, takes the profile its target gives in PROGRAM_PROFILE, or
# direct. A variant not listed here stops make, as does a profile its variant does not allow.
PROGRAM_VARIANT := $(or $(subst $(empty) ,+,$(strip $(VARIANT_DEFINES))),none)
PROGRAM_VARIANT_PROFILE_none :=
PROGRAM_VARIANT_PROFILE_-DDISPLAY_WATCHED := direct
PROGRAM_VARIANT_PROFILE_-DEFI_KERNEL := product
PROGRAM_VARIANT_PROFILE_-DEFI_KERNEL+-DEFI_TEST := efi-test
PROGRAM_VARIANT_PROFILE_-DEFI_KERNEL+-DSESSION_TEST := swift-apps
PROGRAM_VARIANT_PROFILE_-DEFI_KERNEL+-DSITE_TEST := product
PROGRAM_VARIANT_PROFILE_-DGRAPHICS_DEMO := empty
PROGRAM_VARIANT_PROFILE_-DGRAPHICS_DEMO+-DDESKTOP_DEMO := product
PROGRAM_PROFILE ?= $(or $(PROGRAM_VARIANT_PROFILE_$(PROGRAM_VARIANT)),direct)

$(if $(filter undefined,$(origin PROGRAM_VARIANT_PROFILE_$(PROGRAM_VARIANT))), \
	$(error the kernel variant '$(VARIANT_DEFINES)' has no program profile in mk/programs.mk))

# A profile is one of PROGRAM_PROFILES, word for word: the given profile is the text `filter` reads, never
# its pattern, so that `prod%` names no profile.
$(if $(and $(filter 1,$(words $(PROGRAM_PROFILE))),$(filter $(PROGRAM_PROFILES),$(PROGRAM_PROFILE))),, \
	$(error PROGRAM_PROFILE '$(PROGRAM_PROFILE)' is not one of $(PROGRAM_PROFILES)))
$(if $(filter-out $(PROGRAM_PROFILE),$(PROGRAM_VARIANT_PROFILE_$(PROGRAM_VARIANT))), \
	$(error the kernel variant '$(VARIANT_DEFINES)' is built with the $(PROGRAM_VARIANT_PROFILE_$(PROGRAM_VARIANT)) \
	programs, not $(PROGRAM_PROFILE)))

# The programs a kernel of profile $(1) carries: each program in one of the profile's groups, once, in the
# order of their IDs. The bundle finds a program by its ID, so a program left out moves no other.
profile-programs = $(strip $(foreach program,$(PROGRAM_NAMES), \
	$(if $(filter $(PROGRAM_GROUPS_$(program)),$(PROGRAM_PROFILE_GROUPS_$(1))),$(program))))

# The programs this kernel carries.
BUNDLED_PROGRAMS := $(call profile-programs,$(strip $(PROGRAM_PROFILE)))

# The Swift programs of the swift-apps kernel, whose images test-swift-apps checks in that kernel's folder
# whatever this kernel's profile is: a Swift program in no group of that profile is not built there.
SWIFT_APPS_SWIFT_PROGRAMS := $(foreach program,$(call profile-programs,swift-apps), \
	$(if $(filter swift,$(PROGRAM_RUNTIME_$(program))),$(program)))

# MARK: - Programs and their outputs

# Each program is one ELF executable from its source, linked with its runtime's start and library, and
# carried in the kernel's image (the bundle), whose table is made from BUNDLED_PROGRAMS: a name has its
# row and its image or the build fails.
PROGRAM_DIR := $(BUILD_DIR)/programs
PROGRAM_LINKER_SCRIPT := Runtime/ABI/box.ld
PROGRAM_INCLUDE_DIR := Runtime/ABI
PROGRAM_HEADERS := $(PROGRAM_INCLUDE_DIR)/Trap.h
PROGRAM_RUNTIME_SOURCES := $(sort $(wildcard Runtime/C/*.c))
PROGRAM_RUNTIME_OBJECTS := $(patsubst %.c,$(PROGRAM_DIR)/%.o,$(PROGRAM_RUNTIME_SOURCES))

# The inputs of program $(1), its source and extra scripts, that are not there, from the source root.
program-missing = $(filter-out $(patsubst $(MAKEFILE_DIR)/%,%,$(wildcard $(addprefix $(MAKEFILE_DIR)/, \
	$(PROGRAM_SOURCE_$(1)) $(PROGRAM_EXTRA_SCRIPTS_$(1))))),$(PROGRAM_SOURCE_$(1)) $(PROGRAM_EXTRA_SCRIPTS_$(1)))

# The programs whose inputs are all there, and the rest, whose images fail.
COMPLETE_PROGRAMS := $(foreach name,$(PROGRAM_NAMES),$(if $(call program-missing,$(name)),,$(name)))
INCOMPLETE_PROGRAMS := $(filter-out $(COMPLETE_PROGRAMS),$(PROGRAM_NAMES))

# The images, or the objects, of the complete programs of runtime $(1).
program-images = $(foreach name,$(COMPLETE_PROGRAMS),$(if $(filter $(1),$(PROGRAM_RUNTIME_$(name))),$(PROGRAM_DIR)/$(name).elf))
program-objects = $(patsubst %.elf,%.o,$(call program-images,$(1)))

# The object program $(1) is compiled to: a program on the C library has its own folder.
program-object = $(PROGRAM_DIR)/$(if $(filter picolibc,$(PROGRAM_RUNTIME_$(1))),standard/)$(1).o

SWIFT_PROGRAM_IMAGES := $(call program-images,swift)
SWIFT_PROGRAM_OBJECTS := $(SWIFT_PROGRAM_IMAGES:.elf=.o)

# What every Swift program is linked with: its start, its output and its heap, from
# Runtime/Swift/, and the kernel's own `memset`, `memcpy` and `memmove`, which the compiler
# calls (`print` of an integer moves its digits).
SWIFT_RUNTIME_SOURCES := $(sort $(wildcard Runtime/Swift/*.c))
SWIFT_RUNTIME_HEADERS := $(sort $(wildcard Runtime/Swift/*.h))
SWIFT_RUNTIME_OBJECTS := $(patsubst %.c,$(PROGRAM_DIR)/%.o,$(SWIFT_RUNTIME_SOURCES))

# The heap is Swift, one module of the program's allocation hooks and the blocks they share with the
# kernel's heap. A program that allocates nothing is linked without it.
SWIFT_HEAP_SOURCES := Runtime/Swift/heap.swift Kernel/Support/Box/BoxHeap.swift \
	Kernel/Support/Box/BoxHeapRefusal.swift Kernel/Support/Memory/BlockHeap.swift \
	Kernel/Support/Memory/HeapMisuse.swift Kernel/Support/Memory/PageGeometry.swift
SWIFT_HEAP_HEADER := Runtime/Swift/heap.h

# The output is Swift too, the module behind `print` and the program's exit.
SWIFT_OUTPUT_SOURCES := Runtime/Swift/output.swift Runtime/Swift/OutputBuffer.swift
SWIFT_OUTPUT_HEADER := Runtime/Swift/output.h

# So is the input, apart from the output: a program that never reads is linked without it.
SWIFT_INPUT_SOURCES := Runtime/Swift/input.swift
SWIFT_INPUT_HEADER := Runtime/Swift/input.h

# The Swift sources compiled into every Swift program with its own: the system's identity, what
# `ProcessInfo` makes of it, and the other Swift files of the runtime, which are in none of the modules
# above. What a program does not use is left out of its image.
SWIFT_PROGRAM_SUPPORT := Kernel/someOS/SystemIdentity.swift $(sort $(wildcard Kernel/Support/Identity/*.swift)) \
	$(filter-out $(SWIFT_HEAP_SOURCES) $(SWIFT_OUTPUT_SOURCES) $(SWIFT_INPUT_SOURCES),$(sort $(wildcard Runtime/Swift/*.swift)))

# The C functions of the runtime that the programs' own module calls.
SWIFT_PROGRAM_HEADER := Runtime/Swift/program.h
SWIFT_HEAP_OBJECT := $(PROGRAM_DIR)/Runtime/Swift/heap.o
SWIFT_OUTPUT_OBJECT := $(PROGRAM_DIR)/Runtime/Swift/output.o
SWIFT_INPUT_OBJECT := $(PROGRAM_DIR)/Runtime/Swift/input.o
SWIFT_PROGRAM_LIBRARY := $(SWIFT_RUNTIME_OBJECTS) $(SWIFT_OUTPUT_OBJECT) $(SWIFT_INPUT_OBJECT) \
	$(SWIFT_HEAP_OBJECT) $(BUILD_DIR)/objects/Kernel/Arch/aarch64/Runtime/CompilerRuntime.o
ASSEMBLY_PROGRAM_IMAGES := $(call program-images,asm)
ASSEMBLY_PROGRAM_OBJECTS := $(call program-objects,asm)
C_PROGRAM_IMAGES := $(call program-images,c)
C_PROGRAM_OBJECTS := $(call program-objects,c)
STANDARD_PROGRAM_IMAGES := $(call program-images,picolibc)
STANDARD_PROGRAM_OBJECTS := $(patsubst $(PROGRAM_DIR)/%.elf,$(PROGRAM_DIR)/standard/%.o,$(STANDARD_PROGRAM_IMAGES))
INCOMPLETE_PROGRAM_IMAGES := $(patsubst %,$(PROGRAM_DIR)/%.elf,$(INCOMPLETE_PROGRAMS))

# The bundle's list, made from BUNDLED_PROGRAMS: `BUNDLED_PROGRAMS(row)` expands to `row(id, name,
# "bundled/name.elf")` for each program, in the order of their IDs, which `Box/bundle.S` uses for its
# labels and its table.
BUNDLE_LIST := $(PROGRAM_DIR)/bundled-programs.h
BUNDLE_LIST_TEXT := \#define BUNDLED_PROGRAMS(row) \
	$(foreach program,$(BUNDLED_PROGRAMS),row($(PROGRAM_ID_$(program)), $(program), "bundled/$(program).elf"))
LIBC_PORT_DIR := Runtime/Picolibc
LIBC_PORT_SOURCES := $(sort $(wildcard $(LIBC_PORT_DIR)/*.c))
LIBC_PORT_HEADERS := $(sort $(wildcard $(LIBC_PORT_DIR)/*.h))
LIBC_PORT_OBJECTS := $(patsubst %.c,$(PROGRAM_DIR)/%.o,$(LIBC_PORT_SOURCES))
PROGRAM_IMAGES := $(patsubst %,$(PROGRAM_DIR)/%.elf,$(BUNDLED_PROGRAMS))

# The programs as the kernel carries them: the same segments without symbols and debug information,
# which the loader never reads and the kernel's 2 MiB slot has no room for.
BUNDLED_IMAGES := $(patsubst %,$(PROGRAM_DIR)/bundled/%.elf,$(BUNDLED_PROGRAMS))
PROGRAM_OBJECTS := $(ASSEMBLY_PROGRAM_OBJECTS) $(C_PROGRAM_OBJECTS) $(PROGRAM_RUNTIME_OBJECTS) \
	$(SWIFT_PROGRAM_OBJECTS) $(SWIFT_RUNTIME_OBJECTS) $(SWIFT_OUTPUT_OBJECT) $(SWIFT_INPUT_OBJECT) \
	$(SWIFT_HEAP_OBJECT) $(STANDARD_PROGRAM_OBJECTS) $(LIBC_PORT_OBJECTS)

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

# The programs the bundle carries (Kernel/Arch/aarch64/Box/bundle.S): each assembled or compiled by its
# runtime's rule from the source its declaration names, which is a prerequisite of its object, and
# linked at the start of a box's region by `Runtime/ABI/box.ld` into an ELF executable, which the kernel's
# loader reads (Kernel/Support/Box/ELFImage.swift).
$(foreach name,$(COMPLETE_PROGRAMS),$(eval $(call program-object,$(name)): $(PROGRAM_SOURCE_$(name))))

$(ASSEMBLY_PROGRAM_OBJECTS): $(PROGRAM_DIR)/%.o: $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) -target $(TARGET) -g -I $(PROGRAM_INCLUDE_DIR) -c -o $@ $(PROGRAM_SOURCE_$*)

$(C_PROGRAM_OBJECTS): $(PROGRAM_DIR)/%.o: $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(PROGRAM_C_FLAGS) -c -o $@ $(PROGRAM_SOURCE_$*)

$(PROGRAM_RUNTIME_OBJECTS): $(PROGRAM_DIR)/%.o: %.c $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(PROGRAM_C_FLAGS) -c -o $@ $<

$(ASSEMBLY_PROGRAM_IMAGES): $(PROGRAM_DIR)/%.elf: $(PROGRAM_DIR)/%.o $(PROGRAM_LINKER_SCRIPT) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) -o $@ $<

# Compile each Swift application in isolation, with no kernel module search paths.
$(SWIFT_PROGRAM_OBJECTS): $(PROGRAM_DIR)/%.o: $(SWIFT_PROGRAM_SUPPORT) $(SWIFT_RUNTIME_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name Application -import-objc-header $(SWIFT_PROGRAM_HEADER) \
		-c -o $@ $(PROGRAM_SOURCE_$*) $(SWIFT_PROGRAM_SUPPORT)

$(SWIFT_RUNTIME_OBJECTS): $(PROGRAM_DIR)/%.o: %.c $(SWIFT_RUNTIME_HEADERS) $(PROGRAM_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(PROGRAM_C_FLAGS) -c -o $@ $<

$(SWIFT_OUTPUT_OBJECT): $(SWIFT_OUTPUT_SOURCES) $(SWIFT_OUTPUT_HEADER) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name ApplicationOutput \
		-import-objc-header $(SWIFT_OUTPUT_HEADER) -c -o $@ $(SWIFT_OUTPUT_SOURCES)

$(SWIFT_INPUT_OBJECT): $(SWIFT_INPUT_SOURCES) $(SWIFT_RUNTIME_HEADERS) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name ApplicationInput \
		-import-objc-header $(SWIFT_INPUT_HEADER) -c -o $@ $(SWIFT_INPUT_SOURCES)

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

$(LIBC_PORT_OBJECTS): $(PROGRAM_DIR)/%.o: %.c $(LIBC_PORT_HEADERS) $(PROGRAM_HEADERS) \
	$(PICOLIBC_LIBRARY) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(STANDARD_C_FLAGS) -c -o $@ $<

$(STANDARD_PROGRAM_OBJECTS): $(PROGRAM_DIR)/standard/%.o: $(PICOLIBC_LIBRARY) Makefile mk/programs.mk FORCE | check-tools
	@$(BUILD_STEP) $(CLANG) $(STANDARD_C_FLAGS) -c -o $@ $(PROGRAM_SOURCE_$*)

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

# A program's extra linker scripts, after box.ld, in the order of its declaration: heapedge's adds its
# `.edge` section to box.ld's layout.
$(foreach name,$(COMPLETE_PROGRAMS),$(if $(PROGRAM_EXTRA_SCRIPTS_$(name)), \
	$(eval $(PROGRAM_DIR)/$(name).elf: $(PROGRAM_EXTRA_SCRIPTS_$(name))) \
	$(eval $(PROGRAM_DIR)/$(name).elf: PROGRAM_LINK_FLAGS += $(addprefix -T ,$(PROGRAM_EXTRA_SCRIPTS_$(name))))))

# A program without its source or a script fails the build, even with an image left from an earlier one.
$(INCOMPLETE_PROGRAM_IMAGES): FORCE
	@echo "error: the bundled program $(basename $(notdir $@)) has no source or script it names:" \
		"$(call program-missing,$(basename $(notdir $@)))" >&2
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
