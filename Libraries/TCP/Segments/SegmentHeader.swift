/// The header of a TCP segment (RFC 9293, 3.1), and where the data it describes lies.
///
/// The checksum is not this library's: it covers the IP addresses, which only the layer below knows.
/// That layer verifies it before a segment gets here, and fills it in after one leaves.
public struct SegmentHeader: Equatable, Sendable {
    /// The bytes of a header without options.
    public static let byteCount = 20

    /// Where the fields lie after the source port, in bytes.
    private static let destinationPortOffset = 2
    private static let sequenceOffset = 4
    private static let acknowledgmentOffset = 8
    private static let dataOffsetOffset = 12
    private static let flagsOffset = 13
    private static let windowOffset = 14
    private static let checksumOffset = 16
    private static let urgentPointerOffset = 18

    /// How far up its byte the header's length stands, in bits. The lower bits are reserved.
    private static let dataOffsetShift = 4

    /// The bytes of one of the words that the header's length counts.
    private static let wordByteCount = 4

    /// The control bit that makes the acknowledgment number count, `ACK`.
    private static let acknowledgmentFlag: UInt8 = 0x10

    /// The port the segment comes from.
    public let sourcePort: UInt16

    /// The port the segment goes to.
    public let destinationPort: UInt16

    /// The number of the segment's first byte, or of its SYN.
    public let sequence: SequenceNumber

    /// The number the sender expects next, or nil when the segment acknowledges nothing.
    public let acknowledgment: SequenceNumber?

    /// What the segment does besides carrying data.
    public let flags: SegmentFlags

    /// How many bytes the sender takes from the acknowledged number on.
    public let window: UInt16

    /// The most data the sender takes in one segment, or nil when the segment does not say.
    public let maximumSegmentSize: UInt16?

    /// Where the data lies in the bytes the header starts.
    public let payload: Range<Int>

    /// How many sequence numbers the segment takes, `SEG.LEN`: its data, its SYN and its FIN.
    public var sequenceCount: Int {
        payload.count + (flags.contains(.synchronize) ? 1 : 0) + (flags.contains(.finish) ? 1 : 0)
    }

    /// Whether the segment asks for a new connection.
    public var opensConnection: Bool {
        flags.contains(.synchronize) && !flags.contains(.reset) && acknowledgment == nil
    }

    /// The header of a segment that carries `payloadByteCount` bytes.
    init(
        from sourcePort: UInt16, to destinationPort: UInt16, sequence: SequenceNumber,
        acknowledgment: SequenceNumber?, flags: SegmentFlags = [], window: UInt16 = 0,
        maximumSegmentSize: UInt16? = nil, payloadByteCount: Int = 0
    ) {
        let start = Self.byteCount + (maximumSegmentSize == nil ? 0 : SegmentOptions.maximumSegmentSizeByteCount)

        self.sourcePort = sourcePort
        self.destinationPort = destinationPort
        self.sequence = sequence
        self.acknowledgment = acknowledgment
        self.flags = flags
        self.window = window
        self.maximumSegmentSize = maximumSegmentSize
        payload = start..<start + payloadByteCount
    }

    /// The header of the segment that fills `bytes`, whose checksum is right.
    ///
    /// - Throws: ``SegmentError``.
    public init(in bytes: Span<UInt8>) throws(SegmentError) {
        guard bytes.count >= Self.byteCount else {
            throw .truncated
        }

        let headerByteCount = Int(bytes[Self.dataOffsetOffset] >> Self.dataOffsetShift) * Self.wordByteCount

        guard headerByteCount >= Self.byteCount else {
            throw .invalidLength
        }

        guard headerByteCount <= bytes.count else {
            throw .truncated
        }

        let options = try SegmentOptions(in: bytes.extracting(Self.byteCount..<headerByteCount))
        let controlBits = bytes[Self.flagsOffset]
        let acknowledges = controlBits & Self.acknowledgmentFlag != 0
        let knownFlags: SegmentFlags = [.finish, .synchronize, .reset, .push]

        sourcePort = bytes.networkOrder(at: 0)
        destinationPort = bytes.networkOrder(at: Self.destinationPortOffset)
        sequence = SequenceNumber(rawValue: bytes.networkOrder(at: Self.sequenceOffset))
        acknowledgment =
            acknowledges ? SequenceNumber(rawValue: bytes.networkOrder(at: Self.acknowledgmentOffset)) : nil
        flags = SegmentFlags(rawValue: controlBits).intersection(knownFlags)
        window = bytes.networkOrder(at: Self.windowOffset)
        maximumSegmentSize = options.maximumSegmentSize
        payload = headerByteCount..<bytes.count
    }

    /// The reset that answers this segment when it belongs to no connection, or nil when it is a reset
    /// itself (RFC 9293, 3.10.7.1).
    ///
    /// Its numbers are those the sender accepts: what the segment acknowledged, else an
    /// acknowledgment of all of it.
    public func refusal() -> SegmentHeader? {
        guard !flags.contains(.reset) else {
            return nil
        }

        if let acknowledgment {
            return SegmentHeader(
                from: destinationPort, to: sourcePort, sequence: acknowledgment, acknowledgment: nil, flags: .reset)
        }

        return SegmentHeader(
            from: destinationPort, to: sourcePort, sequence: SequenceNumber(rawValue: 0),
            acknowledgment: sequence.advanced(by: sequenceCount), flags: .reset)
    }

    /// Stores the header at the start of `bytes`, with a checksum of zero. The data goes to
    /// ``payload``.
    ///
    /// - Precondition: the header fits there.
    public func store(into bytes: inout MutableSpan<UInt8>) {
        let controlBits = flags.rawValue | (acknowledgment == nil ? 0 : Self.acknowledgmentFlag)

        bytes.storeNetworkOrder(sourcePort, at: 0)
        bytes.storeNetworkOrder(destinationPort, at: Self.destinationPortOffset)
        bytes.storeNetworkOrder(sequence.rawValue, at: Self.sequenceOffset)
        bytes.storeNetworkOrder(acknowledgment?.rawValue ?? 0, at: Self.acknowledgmentOffset)
        bytes[Self.dataOffsetOffset] = UInt8(payload.lowerBound / Self.wordByteCount) << Self.dataOffsetShift
        bytes[Self.flagsOffset] = controlBits
        bytes.storeNetworkOrder(window, at: Self.windowOffset)
        bytes.storeNetworkOrder(0 as UInt16, at: Self.checksumOffset)
        bytes.storeNetworkOrder(0 as UInt16, at: Self.urgentPointerOffset)

        if let maximumSegmentSize {
            SegmentOptions.store(maximumSegmentSize: maximumSegmentSize, into: &bytes, at: Self.byteCount)
        }
    }
}
