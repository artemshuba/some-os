/// What the kernel answers when a domain asks for a buffer it gave its device.
package enum VirtioCollect: Sendable {
    /// The device has returned it: the buffer's slot, the caller's again, where its bytes start, how
    /// many, and how many of them the device wrote.
    case used(slot: SlotName, base: UInt, byteCount: Int, writtenByteCount: Int)

    /// It has not yet: the task waits.
    case waiting

    /// The caller does not hold the device, or the device holds no such request.
    case closed
}
