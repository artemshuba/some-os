import Support

/// A device whose driver is a typed domain, not code in this module: claimed from the inventory,
/// with its first register window mapped and its first interrupt line taken.
///
/// The kernel keeps both parts, and hands the driver domain capabilities over them: its registers,
/// which the domain reaches directly, and its line, whose interrupts the kernel delivers to the
/// domain as wake-ups. It cannot be copied, and its device is claimed by making it, so a device has
/// one driver domain at most.
///
/// Frozen, so the kernel can take its two parts apart, each to the record it keeps them in.
///
/// - Context: Early boot.
@frozen
public struct DomainDevice: ~Copyable {
    /// The entry of the node's `reg` taken: the first, as every device the kernel hands to a domain
    /// has its registers in one window.
    private static let registersEntry = 0

    /// The entry of the node's `interrupts` taken: the first.
    private static let interruptEntry = 0

    /// The device's registers.
    public let window: RegisterWindow

    /// The device's interrupt line, with its trigger.
    public let line: InterruptLine

    /// Claims the device compatible with `name`, maps its first register window into `memory` and
    /// takes its first interrupt.
    ///
    /// - Throws: ``DiscoveryError`` as the claim, the window or the line refuses: the tree has no
    ///   such device, or it lacks the registers or the interrupt, or describes them in a way the
    ///   kernel cannot use. The device is claimed once found, even when a part is refused then.
    /// - Context: Early boot.
    public init<Source: ByteSource, Mapper: DeviceMemoryMapper & ~Copyable>(
        discoveredIn inventory: inout DeviceInventory<Source>,
        compatibleWith name: StaticString,
        mappingInto memory: inout Mapper
    ) throws(DiscoveryError) {
        var device = try inventory.claim(compatibleWith: name)
        let registers = try device.takeRegisters(Self.registersEntry, mappingInto: &memory)
        let line = try device.takeInterrupt(Self.interruptEntry)
        self.init(window: RegisterWindow(registers), line: line)
    }

    /// The device made of its two parts, taken both.
    private init(window: consuming RegisterWindow, line: consuming InterruptLine) {
        self.window = window
        self.line = line
    }
}
