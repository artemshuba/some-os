/// A buffer a device has returned, with how much of it the device wrote.
///
/// Frozen, so a domain can take the buffer out of it.
@frozen
public struct UsedBuffer: ~Copyable {
    /// The buffer, the domain's again.
    public var buffer: PageBuffer

    /// How many bytes the device wrote into it, from its start: zero for a buffer it only read.
    public let writtenByteCount: Int

    /// The buffer `buffer`, of which the device wrote `writtenByteCount` bytes. Only the kernel's
    /// answer makes one.
    package init(buffer: consuming PageBuffer, writtenByteCount: Int) {
        self.buffer = buffer
        self.writtenByteCount = writtenByteCount
    }
}
