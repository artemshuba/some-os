import Support

/// The right to touch one device's registers. It cannot be copied: one driver owns one device.
///
/// A driver receives its region as a value and consumes it, so handing one region to two drivers is
/// the compile error "'region' consumed more than once". Only code in `Drivers` can make a region:
/// the early console from the platform's constant, and a claimed ``Device`` from its device tree
/// node, both internal to the module. The rest of the kernel therefore never holds a region, and a
/// ``Register`` is reached only through a region in hand.
///
/// - Context: Any. The region describes registers; it does no I/O itself.
public struct MMIORegion: ~Copyable {
    /// Where the registers are on the physical bus.
    public let addresses: Range<PhysicalAddress>

    /// The size of the region in bytes.
    public var byteCount: UInt64 {
        addresses.upperBound.rawValue - addresses.lowerBound.rawValue
    }

    /// Makes the region for the registers at `addresses`, which the CPU reaches at the same
    /// addresses: the MMU is off, so every address is identity-mapped.
    ///
    /// - Important: Whoever calls this vouches that `addresses` is a device's register window. The
    ///   region does not check where it starts, but ``register(at:as:)`` checks every register's
    ///   address: with a misaligned start it traps on every request, so a caller whose addresses
    ///   come from outside the kernel checks the start's alignment first and refuses the device.
    init(identityMapped addresses: Range<PhysicalAddress>) {
        self.addresses = addresses
    }
}
