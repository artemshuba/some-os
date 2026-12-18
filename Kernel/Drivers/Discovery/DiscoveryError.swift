import Support

/// Why a device the kernel asked for cannot be handed out.
///
/// Nothing was handed out when one of these is thrown: a refused claim marks no device claimed,
/// and a refused entry is not marked taken. The kernel cannot run without the devices it asks for
/// today, so its caller panics with ``reason``.
public enum DiscoveryError: Error, Equatable {
    /// No enabled child of the root that nobody has claimed is compatible with the name asked for.
    /// The machine lacks the device, or it was claimed before.
    case noSuchDevice

    /// The matching node comes after more children of the root than the inventory tracks. The
    /// device is not reachable until the inventory grows.
    case tooManyDevices

    /// The device has no such entry in `reg` or `interrupts`, its entry does not fit 64 bits or is
    /// cut short, or the index is beyond what a device tracks. The node does not describe what its
    /// driver needs.
    case missingResource

    /// The entry was taken from this device before. The kernel's own wiring is wrong.
    case alreadyTaken

    /// The registers do not start on a 4-byte boundary, are empty, or run past the end of the
    /// address space. The node is malformed; no window is made over it.
    case malformedRegisters

    /// The registers overlap the early console's, which still has an owner. The early console must
    /// be given up first, through the discovered console's initializer.
    case reservedForEarlyConsole

    /// The entry of `interrupts` is not three cells naming a shared peripheral interrupt (type 0,
    /// numbered up to 987) or a private one (type 1, numbered below 16), the two kinds the GIC's
    /// binding gives, with a rising edge or an active-high level; or the interrupt controller cannot
    /// deliver the interrupt it names the way it was asked to: the GICv2 driver enables only a
    /// private interrupt for a core, and routes only a shared one to a driver domain. The kernel
    /// cannot deliver the interrupt.
    case unsupportedInterruptSpecifier

    /// The device's registers do not suit its driver.
    case registers(MMIOError)

    /// The kernel's memory could not map the device's registers, so the driver cannot reach them.
    case cannotMap(MappingError)

    /// The violated expectation, in words for a panic message.
    ///
    /// Part of the boot-test interface: the reason of ``noSuchDevice`` is the one the second-owner
    /// and other-controller tests require, `SECOND_OWNER_PANIC_REASON` in mk/boot-lines.mk. Change both
    /// together.
    public var reason: StaticString {
        switch self {
        case .noSuchDevice: "the device tree has no such device"
        case .tooManyDevices: "the device tree has more devices than the kernel can track"
        case .missingResource: "a device lacks the registers or interrupts its driver needs"
        case .alreadyTaken: "a part of a device was taken twice"
        case .malformedRegisters: "a device's registers are misaligned, empty or out of range"
        case .reservedForEarlyConsole: "a device's registers overlap the early console's"
        case .unsupportedInterruptSpecifier: "a device names an interrupt the kernel cannot deliver"
        case .registers: "a device's registers do not suit its driver"
        case .cannotMap: "a device's registers could not be mapped"
        }
    }
}
