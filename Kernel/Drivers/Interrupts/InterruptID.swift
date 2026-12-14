/// The number an interrupt controller knows one interrupt source by.
///
/// Not a right: nothing can be done with a number alone. The right to a source is an
/// ``InterruptLine``, and only `Drivers` makes an ID, from a device's `interrupts` or from what the
/// controller reports when an interrupt is taken. On a GIC the IDs are 0 to 15 for
/// software-generated interrupts, 16 to 31 for private peripheral ones and 32 to 1019 for shared
/// peripheral ones (Arm IHI 0048B.b, 2.2.1).
public struct InterruptID: Equatable, Sendable {
    /// The number, as the controller's registers hold it.
    public let rawValue: UInt32

    /// The interrupt's number among shared peripheral interrupts, from 0, or nil for one private to a
    /// CPU (Arm IHI 0048B.b, 2.2.1).
    public var sharedNumber: UInt32? {
        rawValue >= GICv2.firstSharedPeripheralID ? rawValue - GICv2.firstSharedPeripheralID : nil
    }

    /// Makes the ID `rawValue`, which the caller has read from the device tree or the controller.
    init(_ rawValue: UInt32) {
        self.rawValue = rawValue
    }
}
