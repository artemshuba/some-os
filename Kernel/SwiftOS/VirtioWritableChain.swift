/// A virtio request whose remaining segments the device writes: built from ``VirtioChain``, or new
/// for a request the device only writes, as the entropy device's (virtio 1.3, 5.4.6).
///
/// It cannot be copied. ``VirtioDevice/submit(_:)-(VirtioWritableChain)`` consumes it; dropped
/// unsent, its buffers go back.
public struct VirtioWritableChain: ~Copyable {
    /// Its buffers and segments.
    package var parts: ChainParts

    /// A request with nothing in it yet, whose segments the device writes.
    public init() {
        parts = ChainParts()
    }

    /// The request of `parts`, which go on with segments the device writes.
    package init(_ parts: ChainParts) {
        self.parts = parts
    }

    deinit {
        parts.closeEvery()
    }

    /// Gives `buffer` up to the request; returns what names it in the request's segments.
    public mutating func add(_ buffer: consuming PageBuffer) -> ChainBuffer {
        parts.add(buffer.chainEntry())
    }

    /// Has the device write `bytes` of `buffer`, one of this request's.
    public mutating func deviceWrites(_ buffer: ChainBuffer, bytes: Range<Int>) {
        parts.append(buffer, bytes: bytes, deviceWrites: true)
    }
}
