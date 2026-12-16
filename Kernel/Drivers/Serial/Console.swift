import Support

/// The console the kernel writes to once it has read the device tree. On this machine a PL011.
///
/// The portable kernel names this and not the driver, so a bottom layer with another console can
/// stand under it unchanged.
public typealias Console = PL011

extension PL011 {
    /// The `compatible` name of the console's device tree node, the PL011's most specific one: the
    /// serial port's node in the device tree QEMU 11.1.4 generates for the test machine says
    /// `compatible = "arm,pl011", "arm,primecell"` (observed in
    /// `Tests/SupportTests/DeviceTree/Fixtures/qemu-virt.dtb`).
    private static var deviceTreeName: StaticString { "arm,pl011" }

    /// The entry of the node's `reg` that holds the port's registers: the node's only entry, in the
    /// same tree.
    private static var registersEntry: Int { 0 }

    /// Claims the console from the inventory in place of the early one, which is given up.
    ///
    /// In order: the early console is consumed, so from here on it has no owner and the compiler
    /// refuses any later use of it; the inventory's reservation of its registers is lifted; the
    /// first enabled PL011 nobody claimed is claimed and its registers taken; and `panic` is told
    /// where they are, so it prints on this port from now on.
    ///
    /// The port is not reprogrammed beyond what ``init(registers:)`` writes. On QEMU the discovered
    /// port is the early one, already running.
    ///
    /// - Throws: ``DiscoveryError`` when the tree has no console the kernel can drive, or
    ///   ``DiscoveryError/registers(_:)`` when its window is smaller than a PL011's. The kernel has
    ///   no console value then, and `panic` still prints at the early console's registers.
    /// - Context: Early boot, with interrupts masked. Called once.
    public init<Source: ByteSource, Mapper: DeviceMemoryMapper & ~Copyable>(
        discoveredIn inventory: inout DeviceInventory<Source>,
        mappingInto memory: inout Mapper,
        replacing early: consuming PL011
    ) throws(DiscoveryError) {
        // The early console's owner is gone from here on, so its registers may be handed out again.
        #if EFI_KERNEL
            let history = early.transcript
            let count = early.recorded
        #endif
        _ = consume early
        inventory.releaseEarlyConsoleRegisters()

        var device = try inventory.claim(compatibleWith: Self.deviceTreeName)
        let registers = try device.takeRegisters(Self.registersEntry, mappingInto: &memory)
        let addresses = registers.addresses

        do {
            try self.init(registers: registers)
        } catch {
            throw .registers(error)
        }

        #if EFI_KERNEL
            transcript = history
            recorded = count
        #endif
        EarlyConsole.consoleMoved(to: addresses)
    }
}
