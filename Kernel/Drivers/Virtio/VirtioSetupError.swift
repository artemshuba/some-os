/// Why a virtio device refused to be set up (virtio 1.3, 3.1.1). The transport resets before
/// the caller releases any memory that was published during partial setup.
public enum VirtioSetupError: Error, Equatable {
    /// The device does not offer `VIRTIO_F_VERSION_1`, feature bit 32: it does not follow version
    /// 1.0 of the standard or later, which every modern device must (virtio 1.3, 6.1).
    case notVersion1

    /// The network profile requires the device-supplied address.
    case missingMAC

    /// Ring allocation failed before the device was activated.
    case noRings

    /// The device cleared `FEATURES_OK` after the driver set it: it does not support the features
    /// the driver accepted (virtio 1.3, 3.1.1, step 6).
    case featuresRefused

    /// The device's selected queue is not there: its `QueueSizeMax` reads zero, or is smaller than the queue
    /// the driver made (virtio 1.3, 4.2.3.2, step 3).
    case queueUnavailable

    /// The device's selected queue is already in use: its `QueueReady` does not read zero after a reset
    /// (virtio 1.3, 4.2.3.2, step 2).
    case queueInUse

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .missingMAC: "the network device offers no MAC address"
        case .noRings: "there is no page for a virtio device's rings"
        case .notVersion1: "a virtio device does not offer version 1 of the standard"
        case .featuresRefused: "a virtio device refused the features the kernel accepted"
        case .queueUnavailable: "a virtio device has no queue the kernel can use"
        case .queueInUse: "a virtio device's queue was in use after a reset"
        }
    }
}
