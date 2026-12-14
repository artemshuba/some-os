/// The buffers of a virtio request the device has returned, with how much the device wrote.
///
/// It cannot be copied. The domain takes each buffer back by what named it in the request
/// (``take(_:)``); the buffers it leaves go back when it is dropped.
public struct UsedChain: ~Copyable {
    /// How many bytes the device wrote, across the segments it writes, in their order.
    public let writtenByteCount: Int

    /// The buffers, in the request's order; nil for one taken.
    private var entries: [ChainEntry?]

    /// The buffers of `entries`, the caller's again, of which the device wrote `writtenByteCount`
    /// bytes. Only the kernel's answer makes one.
    package init(entries: [ChainEntry], writtenByteCount: Int) {
        // Element by element: converting the array whole casts at run time, which Embedded Swift
        // cannot.
        self.entries = entries.map { entry in entry }
        self.writtenByteCount = writtenByteCount
    }

    deinit {
        for case let entry? in entries {
            KernelLink.services.close(entry.slot)
        }
    }

    /// Takes back `buffer`, one of the request's. A failed check in the domain when the request has
    /// no such buffer, or it was taken.
    public mutating func take(_ buffer: ChainBuffer) -> PageBuffer {
        precondition(entries.indices.contains(buffer.index), "a request has no such buffer")

        guard let entry = entries[buffer.index] else {
            preconditionFailure("a request's buffer was taken twice")
        }

        entries[buffer.index] = nil
        return PageBuffer(entry)
    }
}
