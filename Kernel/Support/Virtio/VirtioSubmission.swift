/// A request number names one submission for its whole lifetime. A descriptor head only
/// identifies a chain within its queue until the device returns it (virtio 1.3, 2.7.8).
public struct VirtioSubmission<Buffers> {
    public let number: UInt64
    public let queue: Int
    public let head: UInt16
    public let buffers: Buffers
    public let writableByteCount: Int
    public private(set) var writtenByteCount: Int?

    public init(number: UInt64, queue: Int, head: UInt16, buffers: Buffers, writableByteCount: Int) {
        self.number = number
        self.queue = queue
        self.head = head
        self.buffers = buffers
        self.writableByteCount = writableByteCount
    }

    /// An uncollected result no longer owns its descriptor.
    public func owns(queue index: Int, head descriptor: UInt16) -> Bool {
        queue == index && head == descriptor && writtenByteCount == nil
    }

    /// Only this exact outstanding submission can require another interrupt at registration.
    public func needsWait(for request: UInt64) -> Bool {
        number == request && writtenByteCount == nil
    }

    /// Recording zero is a completion too, in particular on transmit.
    public mutating func complete(written: Int) {
        writtenByteCount = min(written, writableByteCount)
    }
}
