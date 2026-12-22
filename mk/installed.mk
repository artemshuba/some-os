# The installed programs: Swift programs that no kernel carries. The host's tool puts them in the store on a data
# disk's image, and the system finds them there.
#
# Included by the root Makefile right after mk/programs.mk, whose runtime and link flags they share: an
# installed program follows the same ABI as an embedded one, and has no ID.

# MARK: - Inventory

# Every program `make program-disk` can install, by name, with its folder of sources, what it does in a few
# words, and the tool's options for it (`--reads-input` for one that reads its input).
INSTALLED_PROGRAMS := stamp
INSTALLED_FOLDER_stamp := Tests/Guest/Installed/Stamp
INSTALLED_DESCRIPTION_stamp := Prints its build number and words
INSTALLED_OPTIONS_stamp :=

# MARK: - Output

INSTALLED_DIR := $(BUILD_DIR)/installed
INSTALLED_LINKED_IMAGES := $(patsubst %,$(INSTALLED_DIR)/linked/%.elf,$(INSTALLED_PROGRAMS))
INSTALLED_OBJECTS := $(INSTALLED_LINKED_IMAGES:.elf=.o)

# The programs as they are installed: without symbols and debug information, as the kernel carries its own.
INSTALLED_IMAGES := $(patsubst %,$(INSTALLED_DIR)/%.elf,$(INSTALLED_PROGRAMS))

# The number a build of `stamp` prints, and the source that has it: `-D` gives a Swift source no value.
STAMP := 1
STAMP_SOURCE := $(INSTALLED_DIR)/BuildStamp.swift

# What `make program-disk` installs, the image it installs them in, and how large the image is that it makes when
# there is none: a sparse file, as large on the host as what was written to it.
PROGRAMS := $(INSTALLED_PROGRAMS)
PROGRAM_DISK_IMAGE := $(BUILD_DIR)/programs.img
PROGRAM_DISK_SIZE := 64M
PROGRAM_DISK_TOOL = $(SWIFT) run $(HOST_TESTS_FLAGS) ProgramDisk

# MARK: - Rules

$(STAMP_SOURCE): Makefile mk/installed.mk FORCE | check-tools
	@$(BUILD_STEP) sh -c 'printf "%s\n" "$$1" > "$$2"' build-stamp \
		'enum BuildStamp { static let number = $(STAMP) }' $@

# Compile each program in isolation, as the embedded ones are, with no kernel module search paths.
$(foreach name,$(INSTALLED_PROGRAMS), \
	$(eval $(INSTALLED_DIR)/linked/$(name).o: $(sort $(wildcard $(INSTALLED_FOLDER_$(name))/*.swift))))
$(INSTALLED_DIR)/linked/stamp.o: $(STAMP_SOURCE)

$(INSTALLED_OBJECTS): $(SWIFT_PROGRAM_SUPPORT) $(SWIFT_RUNTIME_HEADERS) Makefile mk/programs.mk mk/installed.mk FORCE | check-tools
	@$(BUILD_STEP) $(SWIFTC) $(SWIFT_FLAGS) -module-name Application -import-objc-header $(SWIFT_PROGRAM_HEADER) \
		-c -o $@ $(filter %.swift,$^)

$(INSTALLED_LINKED_IMAGES): %.elf: %.o $(SWIFT_PROGRAM_LIBRARY) $(PROGRAM_LINKER_SCRIPT) Makefile mk/programs.mk mk/installed.mk FORCE | check-tools
	@$(BUILD_STEP) $(LINKER) $(PROGRAM_LINK_FLAGS) --gc-sections -o $@ $< $(SWIFT_PROGRAM_LIBRARY)

$(INSTALLED_IMAGES): $(INSTALLED_DIR)/%.elf: $(INSTALLED_DIR)/linked/%.elf Makefile mk/installed.mk FORCE | check-tools
	@$(BUILD_STEP) $(LLVM_OBJCOPY) --strip-all $< $@

.SECONDARY: $(INSTALLED_OBJECTS) $(INSTALLED_LINKED_IMAGES)

# What `make program-disk` was asked for and this file does not have.
UNKNOWN_INSTALLED_PROGRAMS = $(filter-out $(INSTALLED_PROGRAMS),$(PROGRAMS))
