# The Swift modules above the kernel's own: the libraries, the protocols and the typed domains. Each is
# registered here once, and a domain with the folder it is built from; the rules that build them are in
# the root Makefile's "Kernel" section.
#
# Included by the root Makefile in its "Sources and output" section, after the kernel's own module
# directories and before the search paths, which name the directories here. Every rule that builds one
# of these modules, and Core, lists this file beside the Makefile, so a change to a list here reruns
# the steps that read it.

# MARK: - Libraries and protocols

# The libraries: Swift modules in Libraries/<Name>/, pure logic that a service and its clients share,
# such as a format on the disk. Each is built by the domain rules and sees only the concurrency
# runtime: it holds no capability and knows nothing of the kernel. Protocols and domains may import it.
SWIFT_LIBRARIES := Ethernet IPv4 StoreFormat StoreTrace KeyboardLayout RasterText SomeGraphics
SWIFT_LIBRARY_MODULE_DIR := $(BUILD_DIR)/modules/Libraries
SWIFT_LIBRARY_MODULES := $(patsubst %,$(SWIFT_LIBRARY_MODULE_DIR)/%.swiftmodule,$(SWIFT_LIBRARIES))

# The protocols: Swift modules in Protocols/<Name>/, each the messages of one kind of service, which
# the domains that serve it and those that use it import. A message that carries a capability needs
# a witness only the kernel's package can make, so a protocol is built in that package; otherwise it
# follows the domain rules, importing someOS and the libraries alone.
PROTOCOLS := NetworkLink Block Screen Store
PROTOCOL_MODULE_DIR := $(BUILD_DIR)/modules/Protocols
PROTOCOL_MODULES := $(patsubst %,$(PROTOCOL_MODULE_DIR)/%.swiftmodule,$(PROTOCOLS))

# MARK: - Domains

# The typed domains: Swift modules, each built by the domain rules from the Swift files of its own
# folder and imported by Core, which starts them. They come in three groups, each in a folder of its
# own, named <group>_DOMAINS and <group>_DOMAINS_FOLDER:
#
# - DRIVER: a domain that drives one device through the registers and queues the kernel grants it;
# - SERVICE: a domain that serves the other domains, or the user, over a protocol;
# - GUEST: a domain only the kernel's tests start, to exercise the kernel and the other domains.
#
# Drivers and services never import a guest domain: a domain imports someOS, the protocols and the
# libraries alone (DOMAIN_CHECK).
DRIVER_DOMAINS := Clock Entropy Disk Display Keyboard NetworkDevice
DRIVER_DOMAINS_FOLDER := Domains/Drivers
SERVICE_DOMAINS := Storage Compositor Terminal NetworkService
SERVICE_DOMAINS_FOLDER := Domains/Services
GUEST_DOMAINS := Greeter Ping Pong Faulter Watcher Spinner Counter Client Filler Checker Scribe Author Reader \
	Hoarder Churner Streamer Inspector Replayer NetworkProbe Painter GraphicsDemo
GUEST_DOMAINS_FOLDER := Tests/Guest/Domains
DOMAIN_GROUPS := DRIVER_DOMAINS SERVICE_DOMAINS GUEST_DOMAINS

# Every registered domain, and the folder of each, as DOMAIN_FOLDER_<name>.
DOMAINS := $(foreach group,$(DOMAIN_GROUPS),$($(group)))
$(foreach group,$(DOMAIN_GROUPS),$(foreach domain,$($(group)), \
	$(eval DOMAIN_FOLDER_$(domain) := $($(group)_FOLDER)/$(domain))))
DOMAIN_FOLDERS := $(foreach domain,$(DOMAINS),$(DOMAIN_FOLDER_$(domain)))

# The domains each kernel builds and Core may import: every registered one.
KERNEL_DOMAINS := $(DOMAINS)
DOMAIN_MODULE_DIR := $(BUILD_DIR)/modules/Domains
DOMAIN_MODULES := $(patsubst %,$(DOMAIN_MODULE_DIR)/%.swiftmodule,$(KERNEL_DOMAINS))
DOMAIN_CHECK := Tools/check-domain.sh

# domain-sources: the sources of the domain $(1). The terminal and the graphics demonstration also
# draw the console's glyphs, which the build generates.
domain-sources = $(sort $(wildcard $(DOMAIN_FOLDER_$(1))/*.swift)) \
	$(if $(filter Terminal GraphicsDemo,$(1)),$(CONSOLE_BITMAP))

# MARK: - Checks

# The kernel's own modules, whose names no registered module may take.
KERNEL_MODULE_NAMES := Support Platform Arch Drivers someOS Core

# Stops make: the registration breaks the rule $(1).
module-error = $(error mk/modules.mk: $(1))

# A module name registered twice, as a library, a protocol, a domain or one of the kernel's own.
REGISTERED_MODULE_NAMES := $(KERNEL_MODULE_NAMES) $(SWIFT_LIBRARIES) $(PROTOCOLS) $(DOMAINS)
$(foreach name,$(sort $(REGISTERED_MODULE_NAMES)), \
	$(if $(filter-out 1,$(words $(filter $(name),$(REGISTERED_MODULE_NAMES)))), \
		$(call module-error,the module name $(name) is registered twice)))

# The checks below look in the Makefile's own tree, so that `make -f <path>/Makefile clean` from another
# directory reads the same registry.

# A registered domain whose folder holds no Swift source, which includes a folder that is gone.
$(foreach domain,$(DOMAINS),$(if $(wildcard $(MAKEFILE_DIR)/$(DOMAIN_FOLDER_$(domain))/*.swift),, \
	$(call module-error,domain $(domain): its folder $(DOMAIN_FOLDER_$(domain)) holds no Swift source)))

# A folder of Swift sources in a group's folder that registers no domain.
UNREGISTERED_DOMAIN_FOLDERS := $(filter-out $(DOMAIN_FOLDERS),$(patsubst $(MAKEFILE_DIR)/%/,%,$(sort $(dir \
	$(foreach group,$(DOMAIN_GROUPS),$(wildcard $(MAKEFILE_DIR)/$($(group)_FOLDER)/*/*.swift))))))
$(if $(UNREGISTERED_DOMAIN_FOLDERS), \
	$(call module-error,these folders hold a domain's sources but register none: $(UNREGISTERED_DOMAIN_FOLDERS)))
