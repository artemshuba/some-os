/// What the kernel answers when a domain asks for a buffer it gave its device.
package enum VirtioCollect: Sendable {
    /// The device has returned it, and its buffers are the caller's again: how many bytes the device
    /// wrote.
    case used(writtenByteCount: Int)

    /// It has not yet: the task waits.
    case waiting

    /// The caller does not hold the device, or the device holds no such request.
    case closed
}
