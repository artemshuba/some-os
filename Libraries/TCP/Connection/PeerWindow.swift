/// How much the peer takes, as its segments say (RFC 9293, 3.10.7.4, fifth step).
struct PeerWindow {
    /// How many bytes the peer takes from the first unacknowledged one on, `SND.WND`.
    private(set) var byteCount: Int

    /// The largest window it has offered.
    private(set) var largestByteCount: Int

    /// The numbers of the segment that gave ``byteCount``, `SND.WL1` and `SND.WL2`. An older one does
    /// not change it.
    private var sequence: SequenceNumber
    private var acknowledgment: SequenceNumber

    /// The window the SYN `header` offers to a side whose own SYN is at `initial`.
    init(of header: SegmentHeader, initial: SequenceNumber) {
        byteCount = Int(header.window)
        largestByteCount = byteCount
        sequence = header.sequence
        acknowledgment = initial
    }

    /// Takes the window of a segment that acknowledges everything before `acknowledgment`, unless a
    /// later one has come.
    mutating func update(_ header: SegmentHeader, acknowledgment: SequenceNumber) {
        let sequenceOffset = header.sequence.offset(from: sequence)

        guard sequenceOffset > 0 || sequenceOffset == 0 && acknowledgment.offset(from: self.acknowledgment) >= 0 else {
            return
        }

        byteCount = Int(header.window)
        largestByteCount = max(largestByteCount, byteCount)
        sequence = header.sequence
        self.acknowledgment = acknowledgment
    }
}
