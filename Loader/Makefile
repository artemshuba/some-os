# Build the isolated firmware path. Invoke from the repository root.
TOOLCHAIN ?= $(HOME)/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain
T := $(TOOLCHAIN)/usr/bin
OUT := build/uefi
BOARD := Kernel/Platforms/QEMUVirt/memory-map.ld
PLATFORM := Kernel/Platforms/QEMUVirt/Platform.swift
UART := $(shell sed -nE 's/.*static let earlyConsoleBase[^=]*=[[:space:]]*(0x[0-9A-Fa-f_]+).*/\1/p' $(PLATFORM) | tr -d '_')
KERNEL := Kernel/Arch/aarch64/Boot/kernel.ld
EFI := Loader/EFI
SUPPORT := Kernel/Support
TREE := $(SUPPORT)/Formatting/ByteSink.swift $(SUPPORT)/Memory/ByteSource.swift \
        $(SUPPORT)/Memory/PhysicalAddress.swift $(SUPPORT)/DeviceTree/DeviceTree.swift \
        $(SUPPORT)/DeviceTree/DeviceTreeError.swift $(SUPPORT)/DeviceTree/DeviceTree+Text.swift \
        $(SUPPORT)/DeviceTree/DeviceTree+Node.swift $(SUPPORT)/DeviceTree/DeviceTree+Reservations.swift
IDENTITY := Kernel/someOS/SystemIdentity.swift
SYSTEM_NAME := $(shell sh Tools/system-name.sh)
ifeq ($(SYSTEM_NAME),)
$(error Cannot read the system name)
endif
SWIFT := $(IDENTITY) $(wildcard Loader/Support/*.swift) $(wildcard $(EFI)/*.swift) $(TREE) $(OUT)/Board.swift
FLAGS := -target aarch64-none-none-elf -parse-as-library -enable-experimental-feature Embedded \
         -swift-version 6 -import-objc-header $(EFI)/Entry.h -strict-memory-safety -Werror StrictMemorySafety -warnings-as-errors \
         -Osize -wmo -Xfrontend -disable-stack-protector -Xfrontend -function-sections
PRODUCT := build/efi-kernel/kernel.elf
FIXTURE := $(OUT)/kernel.elf
APP := $(OUT)/normal/BOOTAA64.EFI
VARIANTS := DIRTY SKIP_ZERO BAD_HEADER BUSY STALE ALWAYS_STALE SMALL_MAP SMALL_TREE
FAULTS := $(foreach name,$(VARIANTS),$(OUT)/$(name)/BOOTAA64.EFI)
IMAGE := $(OUT)/$(SYSTEM_NAME).img

.PHONY: image run-uefi run-keyboard test-keyboard test-uefi test-uefi-direct test-uefi-kernel test-uefi-memory test-uefi-fixture uefi-files
.DELETE_ON_ERROR:

# Create a new image. An existing image belongs to the user.
image: $(APP) $(PRODUCT)
	python3 -I Tools/uefi-image.py $(APP) $(PRODUCT) $(IMAGE)

# The host's loopback ports for the guest's web site and for publishing it, and NETWORK=off for a machine without a network card.
SITE_PORT ?= 8080
PUBLISHER_PORT ?= 8081
NETWORK ?= on
NETWORK_FLAGS := --site-port $(SITE_PORT) --publisher-port $(PUBLISHER_PORT) $(if $(filter off,$(NETWORK)),--no-network)

# DATA_DISK names a raw image to attach as a second disk.
DATA_DISK_FLAGS = $(if $(DATA_DISK),--data-disk "$(DATA_DISK)")

# Run the current build on a fresh isolated disk.
run-uefi: $(APP) $(PRODUCT)
	python3 -I Tools/run-uefi.py $(APP) $(PRODUCT) $(NETWORK_FLAGS) $(DATA_DISK_FLAGS)

run-keyboard: $(APP) $(PRODUCT)
	python3 -I Tools/run-uefi.py $(APP) $(PRODUCT) --keyboard $(NETWORK_FLAGS) $(DATA_DISK_FLAGS)

.PHONY: test-terminal
test-terminal: $(APP) $(PRODUCT)
	python3 -I Tests/UEFI/terminal.py $(APP) $(PRODUCT)

test-keyboard: $(APP) $(PRODUCT)
	python3 -I Tests/UEFI/keyboard.py $(APP) $(PRODUCT)

# Every test of the product.
test-uefi-kernel: test-terminal test-keyboard test-uefi-memory test-session test-data-disk test-installed-programs test-site test-site-publication test-site-publisher test-site-faults test-shared-disk

.PHONY: test-session
test-session: $(APP)
	python3 -I Tests/UEFI/session.py $(APP) build/session/kernel.elf

# Programs that no kernel carries, from the disks the root Makefile installed them on.
.PHONY: test-installed-programs
test-installed-programs: $(APP)
	python3 -I Tests/UEFI/installed-programs.py $(APP) $(PRODUCT) build/installed-programs

# The web site of the product's test build, over QEMU's user network.
.PHONY: test-site
test-site: $(APP)
	python3 -I Tests/UEFI/site.py $(APP) build/site/kernel.elf

# The site in the store of a data disk.
.PHONY: test-site-publication
test-site-publication: $(APP)
	python3 -I Tests/UEFI/site-publication.py $(APP) build/site/kernel.elf build/site-store

# Sites published over the network into the store of a data disk, by the product itself.
.PHONY: test-site-publisher
test-site-publisher: $(APP) $(PRODUCT)
	python3 -I Tests/UEFI/site-publisher.py $(APP) $(PRODUCT) build/site-store

# Faults and slow clients around publications, by the test build.
.PHONY: test-site-faults
test-site-faults: $(APP)
	python3 -I Tests/UEFI/site-faults.py $(APP) build/site/kernel.elf build/site-store

.PHONY: test-data-disk
# A second disk of every kind beside the boot disk, and a loader that cannot name the boot disk.
test-data-disk: $(APP) $(OUT)/UNNAMED_DISK/BOOTAA64.EFI
	python3 -I Tests/UEFI/data-disk.py $(OUT) $(PRODUCT) build/data-disk/empty.img

# The site and the installed programs on one data disk.
.PHONY: test-shared-disk
test-shared-disk: $(APP) $(PRODUCT)
	python3 -I Tests/UEFI/shared-disk.py $(APP) $(PRODUCT) build/site/kernel.elf build/shared-disk

# Exercise the product on two RAM sizes, a reserved page and a broken handoff.
test-uefi-memory: uefi-files $(OUT)/GUARD/BOOTAA64.EFI $(OUT)/BAD_HEADER/BOOTAA64.EFI
	python3 -I Tests/UEFI/product.py $(OUT) $(PRODUCT) build/efi-test/kernel.elf

# Only the handoff recipient. Breakage tests need the fixture's exact rejection markers.
test-uefi-fixture: uefi-files
	python3 -I Tests/UEFI/boot.py run $(OUT)

# Test the disk, normal application and the instrumented variants in fresh guests.
test-uefi: uefi-files $(FAULTS)
	$(T)/swift test --package-path Loader --scratch-path $(OUT)/host
	python3 -I Tests/UEFI/boot.py test $(OUT)

# The root build supplies its direct ELF only to this integration test.
test-uefi-direct: uefi-files
	python3 -I Tests/UEFI/boot.py direct $(OUT) "$(DIRECT_KERNEL)"

# Build both files on the ESP.
uefi-files: $(APP) $(FIXTURE)

# Extract the two slot constants from the kernel script without duplicating their values.
$(OUT)/layout.ld: $(BOARD) $(KERNEL) $(EFI)/layout.ld Loader/Makefile
	@mkdir -p $(@D)
	@{ cat $(BOARD); sed -n '/^PAGE_SIZE =/p; /^IMAGE_SLOT_SIZE =/p' $(KERNEL); cat $(EFI)/layout.ld; } >$@

# Assemble and link the independent test kernel.
$(FIXTURE): Tests/UEFI/kernel.S Tests/UEFI/kernel.ld $(OUT)/layout.ld $(PLATFORM) $(IDENTITY) Tools/system-name.sh
	$(T)/clang -target aarch64-none-none-elf -DBOARD_UART=$(UART) -DSYSTEM_NAME='"$(SYSTEM_NAME)"' -c $< -o $(OUT)/kernel.o
	$(T)/ld.lld -static -nostdlib -L $(OUT) -T Tests/UEFI/kernel.ld $(OUT)/kernel.o -o $@

# Swift gets addresses from the actual fixture ELF.
$(OUT)/Board.swift: $(OUT)/fixture.nm Tools/uefi-layout.py
	python3 -I Tools/uefi-layout.py <$< >$@

# Export the same layout for tests that inspect live guest memory.
$(OUT)/fixture.nm: $(FIXTURE)
	$(T)/llvm-nm $< >$@

# Assemble the EL1 transition.
$(OUT)/start.o: $(EFI)/start.S Loader/Makefile
	@mkdir -p $(@D)
	$(T)/clang -target aarch64-none-none-elf -c $< -o $@

# Compile each fault injection in a private directory. No test switch in the normal build.
$(OUT)/%/BOOTAA64.EFI: $(SWIFT) $(OUT)/start.o $(EFI)/Entry.h $(EFI)/payload.ld $(EFI)/wrapper.S Tools/check-payload.py Loader/Makefile
	@mkdir -p $(@D)
	@echo "Building EFI application ($*)"
	@$(T)/swiftc $(FLAGS) $(if $(filter normal,$*),,-D TEST_$*) -c $(SWIFT) -o $(@D)/loader.o
	@$(T)/ld.lld -pie --no-dynamic-linker --no-undefined --gc-sections -T $(EFI)/payload.ld \
	    $(@D)/loader.o $(OUT)/start.o -o $(@D)/loader.elf
	@$(T)/llvm-objcopy -O binary --only-section=.payload $(@D)/loader.elf $(@D)/payload.bin
	@cd $(@D) && $(T)/clang --target=aarch64-pc-windows-msvc -c $(abspath $(EFI)/wrapper.S) -o wrapper.obj
	@$(T)/lld-link /machine:arm64 /nodefaultlib /subsystem:efi_application /entry:start /opt:ref \
	    /timestamp:0 /out:$@ $(@D)/wrapper.obj
	@python3 -I Tools/check-payload.py $(@D)/loader.elf $(@D)/payload.bin $@
