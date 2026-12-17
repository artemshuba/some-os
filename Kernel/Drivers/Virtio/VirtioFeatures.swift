import Support

/// Feature bits of a virtio device, all 64 of them: the device offers some, and the driver accepts
/// what it will use (virtio 1.3, 2.2 and 6).
public struct VirtioFeatures: OptionSet, Sendable {
    /// VIRTIO_NET_F_MAC (virtio 1.3, 5.1.3), meaningful only for device ID 1.
    public static let networkMAC = VirtioFeatures(rawValue: NetworkLayout.macBit)

    /// `VIRTIO_BLK_F_RO`, bit 5: the disk is read-only (virtio 1.3, 5.2.3).
    public static let blockReadOnly = VirtioFeatures(rawValue: 1 << 5)

    /// `VIRTIO_BLK_F_FLUSH`, bit 9: the disk takes a request to write its cache out (virtio 1.3,
    /// 5.2.3).
    public static let blockFlush = VirtioFeatures(rawValue: 1 << 9)

    /// `VIRTIO_F_VERSION_1`, bit 32: the device follows virtio 1.0 and later, not the legacy
    /// interface (virtio 1.3, 6.1).
    public static let version1 = VirtioFeatures(rawValue: 1 << 32)

    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }
}
