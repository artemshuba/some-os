/// What one descriptor of a chain gives the device: bytes at a physical address, to read or to write
/// (virtio 1.3, 2.7.5). Only the kernel makes one, from its own record of a buffer's frames.
public struct DescriptorContent: Sendable {
    /// The physical address of the bytes.
    public let address: UInt64

    /// How many bytes.
    public let byteCount: UInt32

    /// Whether the device writes them, rather than reads them.
    public let deviceWrites: Bool

    /// The `byteCount` bytes at physical `address`, which the device writes when `deviceWrites`.
    public init(address: UInt64, byteCount: UInt32, deviceWrites: Bool) {
        self.address = address
        self.byteCount = byteCount
        self.deviceWrites = deviceWrites
    }
}
