/// Why a virtio device refused a buffer, or did not return it.
public enum VirtioError: Error, Equatable, Sendable {
    /// The domain no longer holds the device.
    case closed

    /// The device refused reinitialization after a reset.
    case unavailable

    /// Every descriptor of the device's queue carries a buffer: the domain waits for one to come back
    /// before it gives another.
    case queueFull

    /// The waiting task was cancelled. The buffers stay with the device until the device is reset.
    case cancelled

    /// The kernel refused the request's layout: too many buffers or segments, or a segment the
    /// device writes that overlaps another. Its buffers go back.
    case invalidChain

    /// A configuration field the device's window does not hold, or one not 4 bytes aligned.
    case outsideConfiguration

    /// The device changed its configuration at every read of the field.
    case unstableConfiguration
}
