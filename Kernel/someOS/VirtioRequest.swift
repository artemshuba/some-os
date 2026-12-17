/// A request given to a virtio device, until the device returns it.
///
/// It cannot be copied, and ``completion()`` consumes it, so each request's buffers come back once.
/// Dropping it leaves the buffers with the device: the kernel takes them back, and their pages, when
/// it resets the device, as the domain's hold on the device ends.
public struct VirtioRequest: ~Copyable, Sendable {
    /// The slot of the device the buffer was given to.
    private let device: SlotName

    /// The kernel's number for the request, unique on its device.
    private let number: UInt64

    /// How many buffers the request gave the device.
    private let bufferCount: Int

    /// The request `number` of `bufferCount` buffers on the device of `device`. Only ``VirtioDevice``
    /// makes one.
    package init(device: SlotName, number: UInt64, bufferCount: Int) {
        self.device = device
        self.number = number
        self.bufferCount = bufferCount
    }

    /// Waits until the device returns the request, and returns its buffers.
    ///
    /// - Throws: ``VirtioError/closed`` when the domain does not hold the device any more,
    ///   ``VirtioError/cancelled`` when the task was cancelled while it waited.
    public consuming func completion() async throws(VirtioError) -> UsedChain {
        let services = KernelLink.services
        var buffers = [ChainEntry?](repeating: nil, count: bufferCount)

        while true {
            var places = buffers.mutableSpan

            switch services.collect(number, from: device, into: &places) {
            case .used(let writtenByteCount):
                return UsedChain(entries: buffers, writtenByteCount: writtenByteCount)

            case .closed:
                throw .closed

            case .waiting:
                do {
                    try await ChannelWait.suspend(.completion(number), on: device)
                } catch {
                    throw .cancelled
                }
            }
        }
    }
}
