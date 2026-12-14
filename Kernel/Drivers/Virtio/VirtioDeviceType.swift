/// What a virtio device is, as its `DeviceID` register says (virtio 1.3, 5 and 4.2.2).
public struct VirtioDeviceType: Equatable, RegisterValue, Sendable {
    /// No device: a placeholder slot, which a driver ignores without an error (virtio 1.3, 4.2.2.2).
    public static let none = VirtioDeviceType(rawValue: 0)

    /// The entropy device, which fills the buffers it is given with random bytes (virtio 1.3, 5.4.1).
    public static let entropy = VirtioDeviceType(rawValue: 4)

    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
}
