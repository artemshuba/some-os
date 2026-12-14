import Drivers

/// What the boot takes from the device tree for the rest of the kernel: the console, and the device
/// whose driver is a typed domain.
///
/// - Context: Early boot, then thread context.
struct DiscoveredMachine: ~Copyable {
    /// The discovered console, which replaced the early one.
    var console: Console

    /// The real-time clock, claimed for the clock domain, which drives it
    /// (``ClockDemonstration``).
    let clock: DomainDevice
}
