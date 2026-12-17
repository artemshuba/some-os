/// Absolute preparation slots in counter units. One outstanding wake, no queue of past frames.
public struct FrameCadence {
    /// Scheduled start for the next sample.
    public private(set) var wake: UInt64

    /// The closest whole counter interval to the requested budget.
    public let period: UInt64

    /// The budget expires at the following slot.
    public var target: UInt64 { wake + period }

    public init(start: UInt64, frequency: UInt64, rate: UInt64) throws(GraphicsError) {
        guard rate > 0, rate <= 1000, frequency >= rate, frequency <= 10_000_000_000 else {
            throw .invalidLayout
        }

        period = (frequency + rate / 2) / rate
        guard start <= UInt64.max - period else { throw .invalidLayout }
        wake = start
    }

    /// Advance from the old deadline, skipping elapsed slots in O(1) even after a long pause.
    public mutating func advance(after completion: UInt64) throws(GraphicsError) -> UInt64 {
        guard completion >= wake, completion <= UInt64.max - 2 * period else { throw .invalidLayout }
        let elapsed = completion - wake
        let steps = max(1, (elapsed + period - 1) / period)
        wake += steps * period
        return steps - 1
    }
}
