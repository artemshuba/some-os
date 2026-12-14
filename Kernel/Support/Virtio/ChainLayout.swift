/// The rules a virtio request's layout follows before the kernel writes it into descriptors: a few
/// buffers, each given whole to the device, and segments of them, the device-readable ones first
/// (virtio 1.3, 2.7.4.2), no device-writable one overlapping another.
///
/// A domain builds its requests so that they hold, but the kernel checks them again: what the
/// device may write is the kernel's to decide (invariant 24).
public enum ChainLayout {
    /// The most buffers one request may give the device.
    public static let maximumBufferCount = 4

    /// The most segments one request may have: the most descriptors its chain takes.
    public static let maximumSegmentCount = 8

    /// Checks `segments` of buffers of `bufferByteCounts` bytes each.
    ///
    /// - Throws: ``ChainRefusal``, the first rule the layout breaks.
    public static func check(_ segments: [ChainSegment], bufferByteCounts: [Int]) throws(ChainRefusal) {
        guard !segments.isEmpty else {
            throw .noSegment
        }

        guard bufferByteCounts.count <= maximumBufferCount else {
            throw .tooManyBuffers
        }

        guard segments.count <= maximumSegmentCount else {
            throw .tooManySegments
        }

        try checkEach(segments, bufferByteCounts: bufferByteCounts)
        try checkOrder(segments)
        try checkWrites(segments)

        for buffer in bufferByteCounts.indices where !segments.contains(where: { $0.buffer == buffer }) {
            throw .unusedBuffer
        }
    }

    /// How many bytes of `segments` the device may write: the most a request's answer can say it
    /// wrote.
    public static func writableByteCount(of segments: [ChainSegment]) -> Int {
        segments.reduce(0) { total, segment in total + (segment.deviceWrites ? segment.byteCount : 0) }
    }

    /// Checks that each segment names a buffer and lies inside it.
    private static func checkEach(_ segments: [ChainSegment], bufferByteCounts: [Int]) throws(ChainRefusal) {
        for segment in segments {
            guard bufferByteCounts.indices.contains(segment.buffer) else {
                throw .unknownBuffer
            }

            guard segment.byteCount > 0 else {
                throw .emptySegment
            }

            guard segment.offset >= 0, segment.byteCount <= bufferByteCounts[segment.buffer] - segment.offset else {
                throw .outsideBuffer
            }
        }
    }

    /// Checks that no segment the device reads follows one it writes.
    private static func checkOrder(_ segments: [ChainSegment]) throws(ChainRefusal) {
        var writing = false

        for segment in segments {
            if segment.deviceWrites {
                writing = true
            } else if writing {
                throw .readableAfterWritable
            }
        }
    }

    /// Checks that no segment the device writes overlaps another segment.
    private static func checkWrites(_ segments: [ChainSegment]) throws(ChainRefusal) {
        for (index, written) in segments.enumerated() where written.deviceWrites {
            for (otherIndex, other) in segments.enumerated() where otherIndex != index && overlap(written, other) {
                throw .overlappingWrite
            }
        }
    }

    /// Whether `first` and `second` share a byte.
    private static func overlap(_ first: ChainSegment, _ second: ChainSegment) -> Bool {
        first.buffer == second.buffer && first.offset < second.offset + second.byteCount
            && second.offset < first.offset + first.byteCount
    }
}
