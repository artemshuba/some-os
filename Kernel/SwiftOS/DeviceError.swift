/// Why a wait for a device's interrupt failed.
public enum DeviceError: Error, Equatable, Sendable {
    /// The domain no longer holds the device's line.
    case closed

    /// The waiting task was cancelled.
    case cancelled
}
