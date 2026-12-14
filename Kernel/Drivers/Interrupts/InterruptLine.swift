import Support

/// The right to one interrupt source: to have the interrupt controller deliver it, and to be told
/// when it fires.
///
/// Only a claimed device makes one, from an entry of its node's `interrupts`, and each entry yields
/// one, so a source has one line. It cannot be copied. The line carries its trigger, which the
/// controller is told for a shared line; a private line's trigger the controller fixes. It carries
/// no priority: the controller gives every line the kernel's one.
///
/// - Context: Any. A line is a value; enabling it is the controller's business.
public struct InterruptLine: ~Copyable {
    /// The number the interrupt controller knows the source by.
    public let id: InterruptID

    /// How the source signals the interrupt.
    public let trigger: InterruptTrigger

    /// Makes the line for the source `id`, signalled as `trigger`. Only ``Device`` calls it, for an
    /// entry of `interrupts` it has not handed out before.
    init(id: InterruptID, trigger: InterruptTrigger) {
        self.id = id
        self.trigger = trigger
    }
}

extension InterruptLine {
    /// Claims the device compatible with `name` and takes entry `index` of its `interrupts`.
    ///
    /// For a device whose driver is not in `Drivers`: the CPU's own timer, which the CPU layer
    /// runs. The portable kernel carries the timer's `compatible` name and the index of its
    /// interrupt from that layer, unread, and gets the line back. A device with a driver in
    /// `Drivers` has its line taken by that driver. The device is claimed by this call, so asking
    /// twice for the same one is refused.
    ///
    /// - Throws: ``DiscoveryError/noSuchDevice`` when no enabled, unclaimed device is compatible
    ///   with `name`; ``DiscoveryError/missingResource`` when it has no such entry of
    ///   `interrupts`; ``DiscoveryError/unsupportedInterruptSpecifier`` when the entry is not one
    ///   this kernel can deliver.
    /// - Context: Early boot.
    public init<Source: ByteSource>(
        discoveredIn inventory: inout DeviceInventory<Source>,
        ofDeviceCompatibleWith name: StaticString,
        at index: Int
    ) throws(DiscoveryError) {
        var device = try inventory.claim(compatibleWith: name)
        self = try device.takeInterrupt(index)
    }
}
