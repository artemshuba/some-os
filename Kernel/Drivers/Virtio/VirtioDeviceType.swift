/// What a virtio device is, as its `DeviceID` register says (virtio 1.3, 5 and 4.2.2).
public struct VirtioDeviceType: Equatable, RegisterValue, Sendable {
    /// No device: a placeholder slot, which a driver ignores without an error (virtio 1.3, 4.2.2.2).
    public static let none = VirtioDeviceType(rawValue: 0)

    /// Network adapter (virtio 1.3, 5.1.1).
    public static let network = VirtioDeviceType(rawValue: 1)

    /// The block device, a disk of 512-byte sectors (virtio 1.3, 5.2.1).
    public static let block = VirtioDeviceType(rawValue: 2)

    /// The entropy device, which fills the buffers it is given with random bytes (virtio 1.3, 5.4.1).
    public static let entropy = VirtioDeviceType(rawValue: 4)

    /// The GPU device, which shows a framebuffer on a display (virtio 1.3, 5.7.1).
    public static let gpu = VirtioDeviceType(rawValue: 16)

    /// Keyboards and pointing devices share this ID (virtio 1.3, 5.8.1).
    public static let input = VirtioDeviceType(rawValue: 18)

    public let rawValue: UInt32

    /// The features the kernel accepts from a device of this type, when the device offers them;
    /// none but ``VirtioFeatures/version1`` for a type it does not drive.
    ///
    /// The block device's: whether the disk is read-only, which a driver should accept (virtio 1.3,
    /// 5.2.6.1), and its flush request. The GPU's: none of 3D, EDID or blob resources, so it runs
    /// in 2D.
    public var acceptedFeatures: VirtioFeatures {
        switch self {
        case .network: [.version1, .networkMAC]
        case .block: [.version1, .blockReadOnly, .blockFlush]
        default: .version1
        }
    }

    /// The device's name, for the kernel's lines.
    public var name: StaticString {
        switch self {
        case .network: "network"
        case .block: "block"
        case .entropy: "entropy"
        case .gpu: "gpu"
        case .input: "input"
        default: "virtio"
        }
    }

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
}
