/// The memory of one connection, taken once and handed from a connection that is over to a new one.
///
/// All of it is set aside: a window once offered is never taken back, so the room behind it has to be
/// there whatever the other connections do.
public struct ConnectionBuffers {
    /// What has come and has not been read.
    var received: ByteQueue

    /// Which bytes past a gap lie in the free room of ``received``.
    var ranges: ReceivedRanges

    /// What has been written and the peer does not have.
    var written: ByteQueue

    /// Empty buffers of the sizes `limits` gives.
    public init(limits: ConnectionLimits) {
        received = ByteQueue(capacity: limits.receiveCapacity)
        ranges = ReceivedRanges(capacity: limits.rangeCount)
        written = ByteQueue(capacity: limits.sendCapacity)
    }

    /// The buffers of a connection that is over, emptied for another.
    init(reusing received: ByteQueue, _ ranges: ReceivedRanges, _ written: ByteQueue) {
        self.received = received
        self.ranges = ranges
        self.written = written
        self.received.removeAll()
        self.ranges.removeAll()
        self.written.removeAll()
    }
}
