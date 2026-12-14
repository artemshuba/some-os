/// A buffer given to a virtio device, until the device returns it.
///
/// It cannot be copied, and ``completion()`` consumes it, so each buffer comes back once. Dropping
/// it leaves the buffer with the device: the kernel takes it back, and its pages, when it resets the
/// device, as the domain's hold on the device ends.
public struct VirtioRequest: ~Copyable {
    /// The slot of the device the buffer was given to.
    private let device: SlotName

    /// The kernel's number for the request, unique on its device.
    private let number: UInt64

    /// The request `number` on the device of `device`. Only ``VirtioDevice/submit(_:for:)`` makes
    /// one.
    package init(device: SlotName, number: UInt64) {
        self.device = device
        self.number = number
    }

    /// Waits until the device returns the buffer, and returns it.
    ///
    /// - Throws: ``VirtioError/closed`` when the domain does not hold the device any more,
    ///   ``VirtioError/cancelled`` when the task was cancelled while it waited.
    public consuming func completion() async throws(VirtioError) -> UsedBuffer {
        let services = KernelLink.services

        while true {
            switch services.collect(number, from: device) {
            case .used(let slot, let base, let byteCount, let writtenByteCount):
                return UsedBuffer(
                    buffer: PageBuffer(slot: slot, base: base, byteCount: byteCount),
                    writtenByteCount: writtenByteCount)

            case .closed:
                throw .closed

            case .waiting:
                do {
                    try await ChannelWait.suspend(.interrupt, on: device)
                } catch {
                    throw .cancelled
                }
            }
        }
    }
}
