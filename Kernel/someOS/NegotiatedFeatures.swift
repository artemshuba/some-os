/// The feature bits a virtio device and the kernel agreed on when the device was set up (virtio
/// 1.3, 2.2): bit `n` for feature `n`. What a bit means depends on the device's type, so a driver
/// domain names the bits of its own device.
public struct NegotiatedFeatures: OptionSet, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }
}
