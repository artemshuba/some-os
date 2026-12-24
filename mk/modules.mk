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
SWIFT_LIBRARIES := Ethernet IPv4 TCP HTTP StoreFormat StoreTrace KeyboardLayout RasterText SomeGraphics ShellSyntax
SWIFT_LIBRARY_MODULE_DIR := $(BUILD_DIR)/modules/Libraries
SWIFT_LIBRARY_MODULES := $(patsubst %,$(SWIFT_LIBRARY_MODULE_DIR)/%.swiftmodule,$(SWIFT_LIBRARIES))

# The protocols: Swift modules in Protocols/<Name>/, each the messages of one kind of service, which
# the domains that serve it and those that use it import. A message that carries a capability needs
# a witness only the kernel's package can make, so a protocol is built in that package; otherwise it
# follows the domain rules, importing someOS and the libraries alone.
PROTOCOLS := NetworkLink Block Screen Store ShellSession ProgramLibrary Transport SiteFormat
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
SERVICE_DOMAINS := Storage Programs Compositor Terminal NetworkService StaticSite SitePublisher Shell
SERVICE_DOMAINS_FOLDER := Domains/Services
GUEST_DOMAINS := Greeter Ping Pong Faulter Watcher Spinner Counter Client Filler Checker Scribe Author Reader \
	Hoarder Churner Streamer Inspector Replayer NetworkProbe StreamEcho StreamProbe Painter GraphicsDemo WakeLoad Sleeper
GUEST_DOMAINS_FOLDER := Tests/Guest/Domains
DOMAIN_GROUPS := DRIVER_DOMAINS SERVICE_DOMAINS GUEST_DOMAINS

# Every registered domain, and the folder of each, as DOMAIN_FOLDER_<name>.
DOMAINS := $(foreach group,$(DOMAIN_GROUPS),$($(group)))
$(foreach group,$(DOMAIN_GROUPS),$(foreach domain,$($(group)), \
	$(eval DOMAIN_FOLDER_$(domain) := $($(group)_FOLDER)/$(domain))))
DOMAIN_FOLDERS := $(foreach domain,$(DOMAINS),$(DOMAIN_FOLDER_$(domain)))

# Each group's modules are built into a folder of their own, DOMAIN_MODULE_FOLDER_<name> for each
# domain, so that Core searches only the folders of the groups its kernel builds: a guest domain's
# module left in a reused build directory cannot satisfy an import the EFI kernels must not make.
DOMAIN_MODULE_DIR := $(BUILD_DIR)/modules/Domains
DRIVER_DOMAINS_MODULE_FOLDER := $(DOMAIN_MODULE_DIR)/Drivers
SERVICE_DOMAINS_MODULE_FOLDER := $(DOMAIN_MODULE_DIR)/Services
GUEST_DOMAINS_MODULE_FOLDER := $(DOMAIN_MODULE_DIR)/Guest
$(foreach group,$(DOMAIN_GROUPS),$(foreach domain,$($(group)), \
	$(eval DOMAIN_MODULE_FOLDER_$(domain) := $($(group)_MODULE_FOLDER))))

# The groups each kernel builds and Core may import. The EFI kernels (EFI_KERNEL_BUILD, in the
# Makefile) boot the product, which needs the drivers and services alone; every other kernel builds
# all three groups, the guest tests' too, for its boot scenarios.
PRODUCT_DOMAIN_GROUPS := DRIVER_DOMAINS SERVICE_DOMAINS
KERNEL_DOMAIN_GROUPS := $(if $(EFI_KERNEL_BUILD),$(PRODUCT_DOMAIN_GROUPS),$(DOMAIN_GROUPS))
KERNEL_DOMAINS := $(foreach group,$(KERNEL_DOMAIN_GROUPS),$($(group)))
DOMAIN_MODULES := $(foreach domain,$(KERNEL_DOMAINS),$(DOMAIN_MODULE_FOLDER_$(domain))/$(domain).swiftmodule)

# domain-search-paths: the search paths of the module folders of the groups $(1).
domain-search-paths = $(foreach group,$(1),-I $($(group)_MODULE_FOLDER))
KERNEL_DOMAIN_SEARCH_PATHS := $(call domain-search-paths,$(KERNEL_DOMAIN_GROUPS))
PRODUCT_DOMAIN_SEARCH_PATHS := $(call domain-search-paths,$(PRODUCT_DOMAIN_GROUPS))
DOMAIN_CHECK := Tools/check-domain.sh

# domain-sources: the sources of the domain $(1). The terminal, compositor and graphics demonstration also
# draw the console's glyphs, and the web server serves the site's files, both of which the build generates.
# Test peers compile under their own service's domain restrictions, outside Core.
SESSION_PEERS := Terminal Compositor Shell
session-peer = $(if $(filter -DSESSION_TEST,$(VARIANT_DEFINES)),$(if $(filter $(1),$(SESSION_PEERS)),Tests/Guest/Peers/$(1)Peer.swift))
domain-sources = $(call session-peer,$(1)) $(sort $(wildcard $(DOMAIN_FOLDER_$(1))/*.swift)) \
	$(if $(filter Terminal GraphicsDemo Compositor,$(1)),$(CONSOLE_BITMAP)) \
	$(if $(filter StaticSite,$(1)),$(SITE_CONTENT))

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
