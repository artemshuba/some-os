import Ethernet
import NetworkLink
import someOS

/// Serializes bookkeeping only. A suspended completion leaves every other slot runnable.
actor Adapter {
    private let device: VirtioDevice
    private let address: UInt64
    private let dma: PageAllowance
    private let delivery: PageAllowance
    private let output: Sender<LinkFrame>
    private var transmitPage: PageBuffer?
    private var receiverClosed = false
    private var received = 0
    private var dropped = 0
    private var transmitted = 0
    private var untouchedCounts = 0

    init(
        device: consuming VirtioDevice, address: UInt64, dma: consuming PageAllowance,
        delivery: consuming PageAllowance, output: consuming Sender<LinkFrame>
    ) {
        self.device = device
        self.address = address
        self.dma = dma
        self.delivery = delivery
        self.output = output
    }

    /// The TX reserve is taken before the first RX submission.
    func start() -> LinkReport? {
        guard let page = try? dma.take(pages: 1) else { return nil }
        transmitPage = consume page

        for _ in 0..<NetworkDevice.receiveCount {
            guard let page = try? dma.take(pages: 1), let pending = post(page) else { return nil }
            let slot = ReceiveSlot(pending)
            Task { await self.receive(slot) }
        }

        return report(true)
    }

    /// One TX at a time bounds the backlog by the link channel's capacity.
    func transmit(_ frame: consuming LinkFrame) async -> LinkReport? {
        guard var page = transmitPage.take() else { return nil }
        let count = Self.prepare(frame, into: &page)

        guard let count else {
            transmitPage = consume page
            return report(false)
        }

        var chain = VirtioChain()
        let part = chain.add(page)
        chain.deviceReads(part, bytes: 0..<count)

        do throws(VirtioError) {
            var used = try await device.submit(chain, on: .transmit).completion()
            transmitPage = used.take(part)
            transmitted &+= 1
            return report(true)
        } catch {
            return nil
        }
    }

    /// Consuming the message here closes its slot before the device gets the copy.
    private static func prepare(_ frame: consuming LinkFrame, into page: inout PageBuffer) -> Int? {
        let range = frame.first
        return frame.second.withBytes { source in
            page.withMutableBytes { bytes in
                VirtioNetHeader.transmit(source, offset: range.offset, length: range.length, into: &bytes)
            }
        }
    }

    private func post(_ page: consuming PageBuffer) -> ReceiveSlot.Pending? {
        var buffer = consume page
        buffer.withMutableBytes { VirtioNetHeader.prepareReceive(&$0) }
        let capacity = buffer.byteCount
        var chain = VirtioWritableChain()
        let part = chain.add(buffer)
        chain.deviceWrites(part, bytes: 0..<capacity)
        guard let request = try? device.submit(chain, on: .receive) else { return nil }
        return ReceiveSlot.Pending(part: part, request: request)
    }

    private func receive(_ slot: ReceiveSlot) async {
        while let pending = slot.pending.take() {
            guard var used = try? await pending.request.completion() else { return }
            let page = used.take(pending.part)
            let message = copyFrame(from: page, written: used.writtenByteCount)

            guard let replacement = post(page) else { return }
            slot.pending = consume replacement

            if let message {
                do throws(ChannelError) {
                    try await output.send(message)
                } catch {
                    guard error == .closed else { return }
                    // TX may outlive the receiving endpoint. Keep collecting the reposted slot.
                    receiverClosed = true
                    dropped &+= 1
                }
            } else {
                dropped &+= 1
            }
        }
    }

    private func copyFrame(from page: borrowing PageBuffer, written: Int) -> LinkFrame? {
        received &+= 1
        return page.withBytes { bytes in
            if written >= VirtioNetHeader.size && VirtioNetHeader.untouchedCount(bytes) {
                untouchedCounts &+= 1
            }

            guard !receiverClosed, let length = VirtioNetHeader.length(bytes, written: written),
                var copy = try? delivery.take(pages: 1)
            else { return nil }

            copy.withMutableBytes { VirtioNetHeader.deliver(bytes, length: length, into: &$0) }
            return Pair(FrameRange(length: length), copy)
        }
    }

    private func report(_ accepted: Bool) -> LinkReport {
        LinkReport(
            address: address, maximumBytes: EthernetFrame.maximumBytes, accepted: accepted, received: received,
            dropped: dropped, transmitted: transmitted, untouchedCounts: untouchedCounts)
    }
}
