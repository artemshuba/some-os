/// One stretch of a virtio request: bytes of one of the request's buffers, which the device reads
/// or writes. Each becomes one descriptor of the request's chain.
public struct ChainSegment: Equatable, Sendable {
    /// Which of the request's buffers the bytes are in, counted from zero.
    public let buffer: Int

    /// Where the bytes start in their buffer.
    public let offset: Int

    /// How many bytes.
    public let byteCount: Int

    /// Whether the device writes the bytes, rather than reads them.
    public let deviceWrites: Bool

    /// The `byteCount` bytes at `offset` in buffer `buffer`, which the device writes when
    /// `deviceWrites`, else reads.
    public init(buffer: Int, offset: Int, byteCount: Int, deviceWrites: Bool) {
        self.buffer = buffer
        self.offset = offset
        self.byteCount = byteCount
        self.deviceWrites = deviceWrites
    }
}
