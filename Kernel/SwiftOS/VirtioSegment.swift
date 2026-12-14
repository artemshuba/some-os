/// One stretch of a virtio request, as the domain hands it to the kernel: bytes of one of its
/// buffers, for the device to read or to write. The kernel checks every one.
package struct VirtioSegment: Sendable {
    /// Which of the request's buffers, counted from zero.
    package let buffer: Int

    /// Where the bytes start in it.
    package let offset: Int

    /// How many bytes.
    package let byteCount: Int

    /// Whether the device writes them, rather than reads them.
    package let deviceWrites: Bool

    /// The `byteCount` bytes at `offset` of buffer `buffer`, which the device writes when
    /// `deviceWrites`.
    package init(buffer: Int, offset: Int, byteCount: Int, deviceWrites: Bool) {
        self.buffer = buffer
        self.offset = offset
        self.byteCount = byteCount
        self.deviceWrites = deviceWrites
    }
}
