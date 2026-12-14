/// What the kernel answers when a domain asks for a buffer it gave its device.
package enum VirtioCollect: Sendable {
    /// The device has returned it: its buffers, the caller's again, in the request's order, and how
    /// many bytes the device wrote.
    case used(buffers: [ChainEntry], writtenByteCount: Int)

    /// It has not yet: the task waits.
    case waiting

    /// The caller does not hold the device, or the device holds no such request.
    case closed
}
