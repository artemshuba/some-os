import Support

/// A device's register window, kept by the kernel for a driver domain: where the registers are, and
/// the right to them, which nobody else holds.
///
/// The domain reaches the registers itself, through SwiftOS's `DeviceRegisters`, which the kernel
/// makes from ``addresses``; the region behind them never leaves this module, so the portable kernel
/// still holds no register and no means to make one. It cannot be copied, so one device's registers
/// go to one driver.
///
/// - Context: Any. It describes registers; it does no I/O itself.
public struct RegisterWindow: ~Copyable {
    /// The registers, mapped at their own addresses as device memory when the device was claimed.
    private let region: MMIORegion

    /// Where the registers are; the CPU reaches them at the same addresses.
    public var addresses: Range<PhysicalAddress> {
        region.addresses
    }

    /// The window over `region`, which a claimed device has just handed out.
    init(_ region: consuming MMIORegion) {
        self.region = region
    }
}
