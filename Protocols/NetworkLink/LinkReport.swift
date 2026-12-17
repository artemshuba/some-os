import someOS

/// One readiness message followed by one receipt per outgoing frame, including refusals.
public struct LinkReport: Transferable, BitwiseCopyable {
    public let address: UInt64
    public let maximumBytes: Int
    public let accepted: Bool
    public let received: Int
    public let dropped: Int
    public let transmitted: Int
    public let untouchedCounts: Int

    public init(
        address: UInt64, maximumBytes: Int, accepted: Bool, received: Int, dropped: Int,
        transmitted: Int, untouchedCounts: Int
    ) {
        self.address = address
        self.maximumBytes = maximumBytes
        self.accepted = accepted
        self.received = received
        self.dropped = dropped
        self.transmitted = transmitted
        self.untouchedCounts = untouchedCounts
    }
}
