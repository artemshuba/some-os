/// Why the kernel refused a virtio request's layout (``ChainLayout``).
public enum ChainRefusal: Error, Equatable {
    /// The request has no segment, so the device would get nothing.
    case noSegment

    /// The request has more buffers than a chain may.
    case tooManyBuffers

    /// The request has more segments than a chain may.
    case tooManySegments

    /// A segment names a buffer the request does not have.
    case unknownBuffer

    /// A segment has no bytes, or a negative count.
    case emptySegment

    /// A segment reaches outside its buffer.
    case outsideBuffer

    /// A segment the device reads comes after one it writes (virtio 1.3, 2.7.4.2).
    case readableAfterWritable

    /// A segment the device writes overlaps another segment: the device would write bytes it was
    /// also given to read, or write them twice.
    case overlappingWrite

    /// A buffer no segment uses: the device would hold it for nothing.
    case unusedBuffer
}
