/// The place of one byte, or of a SYN or a FIN, in a connection's stream (RFC 9293, 3.4).
///
/// The numbers wrap from 2³² - 1 to zero, so two of them have an order only while they lie less than
/// half the circle apart, as those of one connection do. That is no order for sorting, so the type
/// has no `<`: ``offset(from:)`` says which of two comes first.
public struct SequenceNumber: Equatable, Sendable, BitwiseCopyable {
    /// The number as it stands in a segment.
    public let rawValue: UInt32

    /// The number with this value.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// The number `count` places later, or earlier when it is negative.
    public func advanced(by count: Int) -> SequenceNumber {
        SequenceNumber(rawValue: rawValue &+ UInt32(truncatingIfNeeded: count))
    }

    /// How many places this number lies after `other`, negative when it lies before.
    public func offset(from other: SequenceNumber) -> Int {
        Int(Int32(bitPattern: rawValue &- other.rawValue))
    }
}
