import Support

/// A virtio device whose driver is a typed domain: found among the machine's virtio MMIO slots, with
/// its transport and its interrupt line.
///
/// The device tree describes each slot the same way, empty or not (`compatible "virtio,mmio"`, QEMU
/// 11.1.4's `virt` has 32), so which slot holds the device is read from the slots themselves. The
/// kernel keeps the transport, and hands the domain a capability over the device's queue; the line
/// is the kernel's to deliver, as a device line's is.
///
/// Frozen, so the kernel can take its two parts apart, each to the record it keeps them in.
///
/// - Context: Early boot.
@frozen
public struct VirtioDomainDevice: ~Copyable {
    /// The `compatible` name of every virtio MMIO slot, as QEMU's `virt` machine names its 32,
    /// `virtio_mmio@a000000` and up (observed in `Tests/SupportTests/DeviceTree/Fixtures/qemu-virt.dtb`).
    private static let compatibleName: StaticString = "virtio,mmio"

    /// The entry of a slot's `reg` taken: its one window.
    private static let registersEntry = 0

    /// The entry of a slot's `interrupts` taken: its one line (virtio 1.3, 4.2.3.4).
    private static let interruptEntry = 0

    /// The device's transport.
    public let transport: VirtioTransport

    /// The device's interrupt line, with its trigger.
    public let line: InterruptLine

    /// Claims virtio slots from `inventory` in turn, mapping each window into `memory`, until one
    /// holds a modern device of `type`; takes its line.
    ///
    /// Every slot claimed before it stays claimed, with nobody driving it: one is empty, holds a
    /// legacy device or another kind, and the kernel has no driver for it.
    ///
    /// - Throws: ``DiscoveryError/noSuchDevice`` when no slot holds such a device;
    ///   ``DiscoveryError/registers(_:)`` when a slot's window does not hold the control registers;
    ///   another ``DiscoveryError`` as a claim, a window or the line refuses.
    /// - Context: Early boot.
    public init<Source: ByteSource, Mapper: DeviceMemoryMapper & ~Copyable>(
        discoveredIn inventory: inout DeviceInventory<Source>,
        holding type: VirtioDeviceType,
        mappingInto memory: inout Mapper
    ) throws(DiscoveryError) {
        while true {
            var slot = try inventory.claim(compatibleWith: Self.compatibleName)
            let registers = try slot.takeRegisters(Self.registersEntry, mappingInto: &memory)

            guard registers.byteCount >= VirtioTransport.controlRegistersByteCount else {
                throw .registers(
                    .regionTooSmall(
                        requiredByteCount: VirtioTransport.controlRegistersByteCount,
                        actualByteCount: registers.byteCount))
            }

            if VirtioTransport.deviceType(behind: registers) == type {
                let line = try slot.takeInterrupt(Self.interruptEntry)
                self.init(transport: VirtioTransport(registers), line: line)
                return
            }
        }
    }

    /// The device made of its two parts, taken both.
    private init(transport: consuming VirtioTransport, line: consuming InterruptLine) {
        self.transport = transport
        self.line = line
    }
}
