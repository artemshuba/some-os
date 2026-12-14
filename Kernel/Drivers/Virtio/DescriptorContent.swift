/// What one descriptor of a chain gives the device: bytes at a physical address, to read or to write
/// (virtio 1.3, 2.7.5), or a memory entry that names such bytes, which the queue writes into its own
/// page for the device to read. Only the kernel makes one, from its own record of a buffer's frames.
public struct DescriptorContent: Sendable {
    /// The size of a memory entry: `addr` (64 bits), `length` (32), `padding` (32) (virtio 1.3,
    /// 5.7.6.8).
    public static let memoryEntryByteCount = 16

    /// The physical address of the bytes.
    public let address: UInt64

    /// How many bytes.
    public let byteCount: UInt32

    /// Whether the device writes them, rather than reads them.
    public let deviceWrites: Bool

    /// Whether the descriptor gives the device a memory entry naming the bytes, rather than the
    /// bytes themselves.
    public let isMemoryEntry: Bool

    /// The `byteCount` bytes at physical `address`, which the device writes when `deviceWrites`.
    public init(address: UInt64, byteCount: UInt32, deviceWrites: Bool) {
        self.address = address
        self.byteCount = byteCount
        self.deviceWrites = deviceWrites
        isMemoryEntry = false
    }

    /// A memory entry naming the `byteCount` bytes at physical `address`, for the device to read:
    /// a GPU's `virtio_gpu_mem_entry` (virtio 1.3, 5.7.6.8), the one command of a driver's that
    /// names memory. The queue writes it beside the descriptor, so no domain writes the address.
    public static func memoryEntry(naming address: UInt64, byteCount: UInt32) -> Self {
        Self(address: address, byteCount: byteCount)
    }

    /// A memory entry naming `byteCount` bytes at `address`.
    private init(address: UInt64, byteCount: UInt32) {
        self.address = address
        self.byteCount = byteCount
        deviceWrites = false
        isMemoryEntry = true
    }
}
