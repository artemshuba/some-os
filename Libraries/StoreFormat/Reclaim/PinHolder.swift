/// Whoever keeps objects of a store from being freed, such as one open session.
public struct PinHolder: Equatable, Sendable {
    /// Which holder it is since the store was opened.
    let number: UInt64
}
