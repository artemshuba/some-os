/// The state of one interrupt line between the driver and the scheduler. Cancelling a wait
/// leaves it alone, so the next wait can take an interrupt that arrived in the meantime.
///
/// - Context: Thread, one caller at a time.
public enum DeviceLineState: Equatable {
    /// The driver has no interrupt outstanding.
    case idle

    /// The driver asked for an interrupt and the scheduler has yet to deliver it.
    case armed

    /// The scheduler delivered an interrupt and the driver has yet to take it.
    case fired

    /// Requests an interrupt. Returns whether the controller needs to enable the line.
    public mutating func arm() -> Bool {
        guard self == .idle else {
            return false
        }

        self = .armed
        return true
    }

    /// Records an interrupt. Returns whether the waiters should wake.
    public mutating func deliver() -> Bool {
        guard self == .armed else {
            return false
        }

        self = .fired
        return true
    }

    /// Takes a delivered interrupt once, leaving the line idle until the driver asks again.
    public mutating func take() -> Bool {
        guard self == .fired else {
            return false
        }

        self = .idle
        return true
    }
}
