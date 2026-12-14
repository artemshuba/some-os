/// A signal one core sends others through the interrupt controller: on a GIC, a software-generated
/// interrupt, IDs 0 to 15 (Arm IHI 0048B.b, 2.2.1).
///
/// What each signal means is the portable kernel's choice; the controller only carries its number.
public struct CoreSignal: Equatable, Sendable {
    /// How many signals there are: sixteen software-generated interrupts.
    public static let count: UInt32 = 16

    /// The signal's number, below ``count``, which is its interrupt ID.
    public let number: UInt32

    /// Signal `number`, or nil when it is not below ``count``.
    public init?(number: UInt32) {
        guard number < Self.count else {
            return nil
        }

        self.number = number
    }
}
