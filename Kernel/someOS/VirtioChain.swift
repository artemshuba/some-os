/// A virtio request being built, while the device is still to read: buffers given up to it, and
/// segments of them the device reads. ``thenDeviceWrites()`` moves on to the segments the device
/// writes, and nothing the device reads can follow them, so a request keeps the order the standard
/// asks for by its type (virtio 1.3, 2.7.4.2).
///
/// It cannot be copied. ``VirtioDevice/submit(_:)-(VirtioChain)`` consumes it; dropped unsent, its
/// buffers go back.
public struct VirtioChain: ~Copyable {
    /// Its buffers and segments.
    package var parts = ChainParts()

    /// A request with nothing in it yet.
    public init() {}

    deinit {
        parts.closeEvery()
    }

    /// Gives `buffer` up to the request; returns what names it in the request's segments.
    public mutating func add(_ buffer: consuming PageBuffer) -> ChainBuffer {
        parts.add(buffer.chainEntry())
    }

    /// Has the device read `bytes` of `buffer`, one of this request's.
    public mutating func deviceReads(_ buffer: ChainBuffer, bytes: Range<Int>) {
        parts.append(buffer, bytes: bytes, deviceWrites: false)
    }

    /// Has the device read the memory entries that name the pages of `attachment`, which the kernel
    /// writes: ``AttachedBuffer/memoryEntryCount`` of them, each a GPU's `virtio_gpu_mem_entry`
    /// (virtio 1.3, 5.7.6.8). The attachment stays the domain's; the kernel refuses one of another
    /// device.
    public mutating func deviceReadsMemoryEntries(of attachment: borrowing AttachedBuffer) {
        parts.appendMemoryEntries(of: attachment.slot)
    }

    /// Ends the segments the device reads: the request goes on with those it writes.
    public consuming func thenDeviceWrites() -> VirtioWritableChain {
        let parts = self.parts
        self.parts = ChainParts()
        return VirtioWritableChain(parts)
    }
}
