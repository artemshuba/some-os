/// What a virtio request holds while the domain builds it: its buffers, given up to it, and its
/// segments, in order.
package struct ChainParts: Sendable {
    /// The buffers, each named by its place here.
    package private(set) var entries: [ChainEntry] = []

    /// The segments, in the order the device gets them.
    package private(set) var segments: [VirtioSegment] = []

    /// Nothing yet.
    package init() {}

    /// Adds the buffer of `entry`; returns what names it.
    package mutating func add(_ entry: ChainEntry) -> ChainBuffer {
        entries.append(entry)
        return ChainBuffer(index: entries.count - 1)
    }

    /// Adds a segment of `buffer`, `bytes` of it, which the device writes when `deviceWrites`. A
    /// failed check in the domain when `buffer` is not one of these, or `bytes` reaches outside it.
    package mutating func append(_ buffer: ChainBuffer, bytes: Range<Int>, deviceWrites: Bool) {
        precondition(entries.indices.contains(buffer.index), "a segment names a buffer its request does not have")
        precondition(
            bytes.lowerBound >= 0 && bytes.upperBound <= entries[buffer.index].byteCount && !bytes.isEmpty,
            "a segment reaches outside its buffer")
        segments.append(
            VirtioSegment(
                .buffer(index: buffer.index, offset: bytes.lowerBound, byteCount: bytes.count),
                deviceWrites: deviceWrites))
    }

    /// Adds a segment the device reads: the memory entries the kernel writes for the attached buffer
    /// of `slot`.
    package mutating func appendMemoryEntries(of slot: SlotName) {
        segments.append(VirtioSegment(.memoryEntries(of: slot), deviceWrites: false))
    }

    /// Closes every buffer's slot that the caller still holds: a request dropped unsent, or the
    /// ones the device returned and the domain did not take.
    package func closeEvery() {
        for entry in entries {
            KernelLink.services.close(entry.slot)
        }
    }
}
