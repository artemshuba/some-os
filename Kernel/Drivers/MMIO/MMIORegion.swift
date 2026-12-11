import Support

/// The right to touch one device's registers. It cannot be copied: one driver owns one device.
///
/// A driver receives its region as a value and consumes it, so handing one region to two drivers is
/// the compile error "'region' consumed more than once". Only code in `Drivers` can make a region,
/// and the rest of the kernel cannot make a ``Register`` at all.
///
/// - Context: Any. The region describes registers; it does no I/O itself.
public struct MMIORegion: ~Copyable {
    /// The size of every register in bytes, and the alignment each one needs.
    private static let registerByteCount = UInt64(MemoryLayout<UInt32>.size)

    /// Where the registers are on the physical bus.
    public let addresses: Range<PhysicalAddress>

    /// The size of the region in bytes.
    public var byteCount: UInt64 {
        addresses.upperBound.rawValue - addresses.lowerBound.rawValue
    }

    /// Makes the region for the registers at `addresses`, which the CPU reaches at the same
    /// addresses: the MMU is off, so every address is identity-mapped.
    ///
    /// - Important: Whoever calls this vouches that `addresses` is a device's register window.
    init(identityMapped addresses: Range<PhysicalAddress>) {
        self.addresses = addresses
    }

    /// The register `byteOffset` bytes into the region.
    ///
    /// - Important: Traps when the register lies outside the region or is misaligned. A driver
    ///   checks the region's size once, when it takes the region, and then asks only for its own
    ///   fixed offsets.
    public borrowing func register<Value: RegisterValue>(
        at byteOffset: UInt64,
        as type: Value.Type = Value.self
    ) -> Register<Value> {
        precondition(byteOffset % Self.registerByteCount == 0, "a register must be aligned to its size")
        precondition(
            byteOffset < byteCount && byteCount - byteOffset >= Self.registerByteCount,
            "a register must lie inside its region"
        )

        let address = addresses.lowerBound.advanced(by: byteOffset)
        return Register(address: UInt(address.rawValue))
    }
}
