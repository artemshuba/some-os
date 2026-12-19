/// The control bits of a segment that this library acts on (RFC 9293, 3.1).
///
/// The acknowledgment bit is not among them: ``SegmentHeader/acknowledgment`` is nil without it. The
/// urgent bit and those of congestion notification are ignored.
public struct SegmentFlags: OptionSet, Sendable, BitwiseCopyable {
    /// `FIN`: the sender has no more data. It takes one sequence number, after the data.
    public static var finish: SegmentFlags { SegmentFlags(rawValue: 1 << 0) }

    /// `SYN`: the sender's first segment. It takes one sequence number, before the data.
    public static var synchronize: SegmentFlags { SegmentFlags(rawValue: 1 << 1) }

    /// `RST`: the connection is gone.
    public static var reset: SegmentFlags { SegmentFlags(rawValue: 1 << 2) }

    /// `PSH`: the sender has nothing more to send right now.
    public static var push: SegmentFlags { SegmentFlags(rawValue: 1 << 3) }

    /// The bits, where they stand in the header's byte of control bits.
    public let rawValue: UInt8

    /// The flags with these bits.
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }
}
