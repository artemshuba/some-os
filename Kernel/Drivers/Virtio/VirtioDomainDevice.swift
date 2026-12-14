import Support

/// A virtio device whose driver is a typed domain: found among the machine's virtio MMIO slots
/// (``VirtioInventory``), with its transport and its interrupt line.
///
/// The kernel keeps the transport, and hands the domain a capability over the device's queue; the
/// line is the kernel's to deliver, as a device line's is.
///
/// Frozen, so the kernel can take its two parts apart, each to the record it keeps them in.
///
/// - Context: Early boot, then thread context.
@frozen
public struct VirtioDomainDevice: ~Copyable {
    /// The device's registers, through the virtio MMIO transport.
    public let transport: VirtioTransport

    /// The device's interrupt line.
    public let line: InterruptLine

    /// Where the device's slot starts, for the kernel's lines.
    public let address: PhysicalAddress

    /// The device whose slot at `address` the inventory claimed, with its `transport` and `line`.
    init(transport: consuming VirtioTransport, line: consuming InterruptLine, address: PhysicalAddress) {
        self.transport = transport
        self.line = line
        self.address = address
    }
}
