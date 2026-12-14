/// One stretch of a virtio request, as the domain hands it to the kernel: bytes of one of its
/// buffers, for the device to read or to write, or the memory entries of an attached buffer, which
/// the kernel writes for the device to read. The kernel checks every one.
package struct VirtioSegment: Sendable {
    /// What a segment gives the device.
    package enum Bytes: Sendable {
        /// `byteCount` bytes at `offset` of the request's buffer `index`, counted from zero.
        case buffer(index: Int, offset: Int, byteCount: Int)

        /// The memory entries naming the pages of the attached buffer of `slot`, which the kernel
        /// writes (``AttachedBuffer``).
        case memoryEntries(of: SlotName)
    }

    /// What it gives the device.
    package let bytes: Bytes

    /// Whether the device writes it, rather than reads it.
    package let deviceWrites: Bool

    /// The segment of `bytes`, which the device writes when `deviceWrites`.
    package init(_ bytes: Bytes, deviceWrites: Bool) {
        self.bytes = bytes
        self.deviceWrites = deviceWrites
    }
}
