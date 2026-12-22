import Drivers
import Support
import someOS

/// Owns the transport, interrupt line and one ring page per queue. A submitted buffer
/// is kernel-held until collection or reset. Attached frames stay pinned even if their
/// holder disappears before reset (invariant 24).
///
/// - Context: Thread, as kernel code.
final class VirtioPort {
    /// A buffer a request gives the device: its slot, which the kernel holds meanwhile, and its
    /// frames.
    struct GivenBuffer {
        /// The buffer's slot.
        let slot: SlotID

        /// The buffer's frames.
        let frames: BufferFrames
    }

    private typealias Request = VirtioSubmission<[GivenBuffer]>

    #if SELFTEST_SHORT_REPLIES
        /// How many bytes fewer than it wrote a device says it wrote, in a kernel built to show that
        /// its drivers read only what their devices say they wrote: one, the last byte of every
        /// answer, a block request's status or a GPU response's header.
        private static let shortReplyByteCount = 1
    #endif

    /// The pages the queue's rings take.
    private static let ringPageCount = SplitQueue.ringsByteCount >> PageGeometry.pageShift

    /// The bytes of one configuration word: a field is 32 or 64 bits, read 4 bytes at a time
    /// (virtio 1.3, 4.2.2.2).
    private static let configurationWordByteCount = 4

    /// The device's line.
    let line: DeviceLine

    /// How many buffers went back to the pool from here, after a reset, not collected.
    private(set) var buffersTakenBack = 0

    /// How many attached buffers went back to the pool from here only at a reset, as their slots
    /// closed while the device could still read them.
    private(set) var attachmentsKeptUntilReset = 0

    /// How many attachments a reset ended while their buffers' slots were open: the buffers stayed
    /// their holders', no longer attached.
    private(set) var attachmentsEndedByReset = 0

    /// The device's registers.
    private let transport: VirtioTransport

    /// The features the device and the kernel agreed on at the last setup.
    private(set) var features: VirtioFeatures = []

    /// The queue's rings, and the driver's count of them.
    private var queues: [SplitQueue] = []

    var isNetwork: Bool { transport.type == .network }

    #if SELFTEST_NET || SELFTEST_TCP || SITE_TEST
        var faultOnTransmit = false
        #if SELFTEST_NET || SELFTEST_TCP
            var observations = NetworkObservations()
            private(set) var overlappingHeads = 0
            private(set) var postedReceives = 0

            var sizes: [Int] { queues.map { $0.size } }
        #endif
    #endif

    /// The contiguous ring pages live until the port goes.
    private var rings: PageFrameRun?

    /// The buffers the device holds, or returned and the domain has not collected, oldest first.
    private var requests: [Request] = []

    /// The attached buffers whose slots are open, until their slots close or the device is reset.
    private var attached: [BufferFrames] = []

    /// The attached buffers whose slots closed while the device could still read them, until its
    /// next reset.
    private var lettingGo: [BufferFrames] = []

    /// Whether the device is set up; false after a reset, until the next submission sets it up.
    private var isLive = true

    /// The number of the next request.
    private var nextNumber: UInt64 = 1

    /// Whether the port holds nothing: no buffer, given or attached, the device reset, and its line at
    /// rest. Every port is when no domain holds it.
    var isQuiet: Bool {
        requests.isEmpty && attached.isEmpty && lettingGo.isEmpty && transport.isReset && line.isAtRest
    }

    /// Existing required devices retain their boot policy.
    convenience init(_ device: consuming VirtioDomainDevice) {
        do {
            try self.init(opening: device)
        } catch {
            panic(error.reason)
        }
    }

    /// Do not adopt the interrupt line until every queue has been accepted.
    init(opening device: consuming VirtioDomainDevice) throws(VirtioSetupError) {
        guard let pages = KernelHeap.takeBufferPages(Self.ringPageCount * device.transport.queueCount) else {
            throw .noRings
        }

        do {
            let base = UInt(pages.first.rawValue)
            features = try device.transport.bringUp(ringsAt: base, pageCount: pages.count, queues: &queues)
        } catch {
            // The transport completed reset even if a previous queue was already live.
            KernelHeap.returnBufferPages(pages)
            throw error
        }

        transport = device.transport
        line = DeviceLine(adopting: device.line)
        rings = consume pages
    }

    deinit {
        transport.reset()

        if let rings = rings.take() {
            KernelHeap.returnBufferPages(rings)
        }
    }

    // MARK: - The driver's operations

    /// The features the device and the kernel agreed on, setting the device up first when a close
    /// reset it.
    func agreedFeatures() throws(VirtioError) -> VirtioFeatures {
        try setUpWhenReset()
        return features
    }

    /// The configuration field of `wordCount` 32-bit words, 1 or 2, at `offset` bytes into the
    /// device's configuration. Sets the device up first when a close reset it.
    ///
    /// - Throws: ``VirtioError/outsideConfiguration`` when the field does not lie inside the
    ///   device's window, 4 bytes aligned; ``VirtioError/unstableConfiguration`` when the device kept
    ///   changing it.
    func readConfiguration(at offset: Int, wordCount: Int) throws(VirtioError) -> UInt64 {
        let byteCount = wordCount * Self.configurationWordByteCount

        guard wordCount == 1 || wordCount == 2, offset >= 0, offset % Self.configurationWordByteCount == 0,
            byteCount <= Int(transport.configurationByteCount) - offset
        else {
            throw .outsideConfiguration
        }

        try setUpWhenReset()

        guard let value = transport.readConfiguration(at: UInt64(offset), wordCount: wordCount) else {
            throw .unstableConfiguration
        }

        return value
    }

    /// Attaches `frames`, a buffer's that is not attached and not in flight: the device may read
    /// them from here on, until it is reset.
    func attach(_ frames: BufferFrames) {
        precondition(frames.attachment == nil && !frames.isInFlight, "a buffer attached or in flight was attached")
        frames.attachment = self
        frames.isInFlight = true
        attached.append(frames)
    }

    /// Gives the device a request: `segments` of `buffers`, whose slots `holder` holds, and of
    /// `attachments`, attached to this port, which ``ChainLayout`` accepted, an attachment's segment
    /// counting after every buffer; tells the device, and returns the request's number, or nil when
    /// the queue has no room. The buffers' slots are the kernel's from then on; the attachments'
    /// stay `holder`'s.
    func submit(
        _ buffers: [GivenBuffer],
        attachments: [BufferFrames],
        segments: [ChainSegment],
        heldBy holder: SlotHolder,
        on index: Int
    ) throws(VirtioError) -> UInt64? {
        try setUpWhenReset()

        let contents = segments.map { segment in
            guard segment.buffer < buffers.count else {
                let attached = attachments[segment.buffer - buffers.count]
                return DescriptorContent.memoryEntry(
                    naming: UInt64(attached.start), byteCount: UInt32(attached.byteCount))
            }

            return DescriptorContent(
                address: UInt64(buffers[segment.buffer].frames.start) + UInt64(segment.offset),
                byteCount: UInt32(segment.byteCount), deviceWrites: segment.deviceWrites)
        }

        guard let head = queues[index].offer(contents) else {
            return nil
        }

        for buffer in buffers {
            DomainRegistry.move(buffer.slot, from: holder, to: .kernel)
            buffer.frames.isInFlight = true
        }

        #if SELFTEST_NET || SELFTEST_TCP
            if isNetwork {
                if index == 0 { postedReceives += 1 }
                if requests.contains(where: { $0.owns(queue: 1 - index, head: head) }) { overlappingHeads += 1 }
            }
        #endif

        let number = nextNumber
        nextNumber += 1
        requests.append(
            Request(
                number: number, queue: index, head: head, buffers: buffers,
                writableByteCount: ChainLayout.writableByteCount(of: segments)))
        transport.notify(index)
        return number
    }

    /// Hands request `number`'s buffers back to `holder`, written to `places` in their order, when the
    /// device has returned it; else arms the line, for the caller to wait. `.closed` when the port holds
    /// no such request of as many buffers as there are places.
    func collect(
        _ number: UInt64,
        for holder: SlotHolder,
        into places: inout MutableSpan<ChainEntry?>
    ) -> VirtioCollect {
        serveDevice()

        guard let index = requests.firstIndex(where: { $0.number == number }),
            requests[index].buffers.count == places.count
        else {
            return .closed
        }

        guard let written = requests[index].writtenByteCount else {
            line.arm()
            return .waiting
        }

        let request = requests.remove(at: index)
        #if SELFTEST_NET || SELFTEST_TCP
            if isNetwork { observations.collect(request.queue, request.buffers[0].frames.number, written) }
        #endif

        for (place, buffer) in request.buffers.enumerated() {
            buffer.frames.isInFlight = false
            DomainRegistry.move(buffer.slot, from: .kernel, to: holder)
            places[place] = ChainEntry(
                slot: SlotName(buffer.slot), base: buffer.frames.start, byteCount: buffer.frames.byteCount)
        }

        return .used(writtenByteCount: written)
    }

    // MARK: - The kernel's

    /// Forgets `holder`'s waiting tasks as it ends a life, and disables the line. The buffers stay
    /// with the device: the slot is closed next, or lent to the next life.
    func holderEnded(_ holder: SlotHolder) {
        line.reset(droppingWaitersOf: holder)
    }

    /// Returns the port to quiet as its slot closes: disables the line and wakes its waiting tasks,
    /// resets the device, then gives every buffer it still holds back to the pool, and every attached
    /// buffer whose slot closed, and ends the attachment of every buffer whose slot is open.
    func close() {
        line.close()
        transport.reset()
        isLive = false

        let held = requests
        requests = []

        for request in held {
            takeBack(request)
        }

        let released = lettingGo
        lettingGo = []

        for frames in released {
            detach(frames)
            attachmentsKeptUntilReset += 1
        }

        let stillHeld = attached
        attached = []

        // The device reads them no more: each stays its holder's, a buffer no request can name.
        for frames in stillHeld {
            frames.attachment = nil
            frames.isInFlight = false
            attachmentsEndedByReset += 1
        }
    }

    /// Takes the frames of an attached buffer whose slot closed: gives them back now when the device
    /// was reset since, else keeps them until its next reset, as it may still read them.
    func letGo(_ frames: BufferFrames) {
        attached.removeAll { $0 === frames }

        if transport.isReset {
            detach(frames)
        } else {
            lettingGo.append(frames)
        }
    }

    /// After close, start with fresh indices for every queue and keep the request counter.
    private func setUpWhenReset() throws(VirtioError) {
        guard !isLive else { return }

        do {
            features = try transport.bringUp(ringsAt: queues[0].base, pageCount: queues.count, queues: &queues)
            isLive = true
        } catch {
            if isNetwork || transport.type == .gpu || transport.type == .input { throw .unavailable }
            panic(error.reason)
        }
    }

    func networkAddress() throws(VirtioError) -> UInt64 {
        guard isNetwork else { throw .outsideConfiguration }
        try setUpWhenReset()
        guard let address = transport.networkAddress(features: features) else { throw .unstableConfiguration }
        return address
    }

    /// Registration and the second check run under the same kernel lock. A peer can have
    /// taken the line and recorded this result since collect returned waiting.
    func wait(for number: UInt64, _ waker: TaskWaker, id: UInt64, heldBy holder: SlotHolder) {
        guard requests.contains(where: { $0.needsWait(for: number) }) else {
            waker.wake()
            return
        }

        line.wait(waker, id: id, heldBy: holder)
    }

    /// Serves the device: takes the line's interrupt, acknowledges its causes so that a later one
    /// raises the line again, then records each buffer the used ring returned. In that order, so a
    /// buffer the device returns after the scan interrupts anew.
    private func serveDevice() {
        _ = line.take()
        transport.acknowledgeInterrupt()

        var progressed = false

        for queue in queues.indices {
            while let used = queues[queue].takeUsed() {
                guard let index = requests.firstIndex(where: { $0.owns(queue: queue, head: used.descriptor) }) else {
                    panic("a virtio device returned a buffer it was not given")
                }

                let reported = Int(used.writtenByteCount)
                #if SELFTEST_SHORT_REPLIES
                    let bounded = min(reported, requests[index].writableByteCount)
                    let written = max(bounded - Self.shortReplyByteCount, 0)
                #else
                    let written = reported
                #endif
                requests[index].complete(written: written)
                progressed = true
            }
        }

        if progressed { line.wakeForCompletions() }
    }

    /// Gives the frames of an attached buffer back to the pool: only once the device is reset, so it
    /// reads them no more.
    private func detach(_ frames: BufferFrames) {
        precondition(transport.isReset, "an attached buffer went back while its device could still read it")
        frames.attachment = nil
        frames.isInFlight = false
        frames.release()
    }

    /// Gives `request`'s buffers back to the pool by closing their slots: only once the device is
    /// reset, so it writes them no more.
    private func takeBack(_ request: Request) {
        precondition(transport.isReset, "a buffer went back while its device could still write it")

        for buffer in request.buffers {
            buffer.frames.isInFlight = false
            DomainRegistry.close(buffer.slot, heldBy: .kernel)
            buffersTakenBack += 1
        }
    }
}
