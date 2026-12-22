import Drivers

/// What the boot takes from the device tree for the rest of the kernel: the console, and the devices
/// whose drivers are typed domains.
///
/// - Context: Early boot, then thread context.
struct DiscoveredMachine: ~Copyable {
    /// The discovered console, which replaced the early one.
    var console: Console

    #if EFI_KERNEL || GRAPHICS_DEMO
        /// Total physical RAM described by the board, including reserved pages.
        let memoryMiB: UInt64

        /// The first keyboard, when present. Serial-only machines need no input device.
        let keyboard: VirtioDomainDevice?
        let pointer: PointerPort?

        #if EFI_KERNEL
            /// The first block device that is not the boot disk, when the machine has one and the loader named
            /// the boot disk.
            let dataDisk: VirtioDomainDevice?
        #endif

        /// Optional monitor for the persistent console.
        let gpu: VirtioDomainDevice?

        #if EFI_KERNEL
            /// The network card, when present: the system then serves its web site.
            let network: VirtioDomainDevice?

            /// The entropy device, which the network's secrets come from; without it there is no network.
            let entropy: VirtioDomainDevice?
        #endif
    #else
        /// Only the dedicated network profile starts a driver.
        let network: VirtioDomainDevice?

        /// The real-time clock, claimed for the clock domain, which drives it
        /// (``ClockDemonstration``).
        let clock: DomainDevice

        /// The virtio entropy device, found for the entropy domain, which drives it
        /// (``EntropyDemonstration``).
        let entropy: VirtioDomainDevice

        /// The virtio block device, found for the disk domain.
        let block: VirtioDomainDevice

        /// The virtio GPU device, found for the display domain.
        let gpu: VirtioDomainDevice
    #endif
}
