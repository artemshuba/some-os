import Drivers
import Support
import someOS

extension DomainServices {
    /// A capability over `port`'s device held by `holder`, minted by the kernel as part of its grant.
    static func mintVirtio(over port: VirtioPort, heldBy holder: SlotHolder) -> VirtioDevice {
        let slot = TypedDomain.asKernel { DomainRegistry.mintForGrant(.virtio(port), heldBy: holder) }
        return VirtioDevice(slot: SlotName(slot))
    }

    // MARK: - KernelServices

    func features(of device: SlotName) throws(VirtioError) -> UInt64 {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(VirtioError) in
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                throw .closed
            }

            return try port.agreedFeatures().rawValue
        }
    }

    func readConfiguration(of device: SlotName, at offset: Int, wordCount: Int) throws(VirtioError) -> UInt64 {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(VirtioError) in
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                throw .closed
            }

            return try port.readConfiguration(at: offset, wordCount: wordCount)
        }
    }

    func attach(_ buffer: SlotName, to device: SlotName) throws(VirtioError) {
        let actor = TypedDomain.actingHolder

        try TypedDomain.asKernel { () throws(VirtioError) in
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor),
                case .buffer(let frames)? = DomainRegistry.content(of: SlotID(buffer), heldBy: actor),
                frames.attachment == nil
            else {
                throw .closed
            }

            guard !port.isNetwork else { throw .invalidChain }
            port.attach(frames)
        }
    }

    func networkAddress(of device: SlotName) throws(VirtioError) -> UInt64 {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(VirtioError) in
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                throw .closed
            }

            return try port.networkAddress()
        }
    }

    func submit(_ parts: ChainParts, to device: SlotName, on queue: NetworkQueue?) throws(VirtioError) -> UInt64 {
        let actor = TypedDomain.actingHolder

        #if SELFTEST_NET || SELFTEST_TCP || SITE_TEST
            var injectFault = false
        #endif

        let result = try TypedDomain.asKernel { () throws(VirtioError) -> UInt64 in
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                throw .closed
            }

            let buffers = try Self.buffers(of: parts, heldBy: actor)
            var attachments: [BufferFrames] = []
            var segments: [ChainSegment] = []

            for segment in parts.segments {
                segments.append(
                    try Self.layout(
                        of: segment, bufferCount: buffers.count, attachments: &attachments, on: port, heldBy: actor))
            }

            // The kernel's own record of each buffer's size, not the domain's, bounds the segments;
            // an attachment's segment is its memory entries, which the kernel writes.
            let byteCounts =
                buffers.map { $0.frames.byteCount }
                + attachments.map { _ in DescriptorContent.memoryEntryByteCount }

            do {
                try ChainLayout.check(segments, bufferByteCounts: byteCounts)
            } catch {
                throw .invalidChain
            }

            guard port.isNetwork == (queue != nil) else { throw .invalidChain }

            if let queue {
                let page = 1 << PageGeometry.pageShift
                guard attachments.isEmpty, byteCounts == [page],
                    NetworkLayout.accepts(
                        receiving: queue == .receive, segments: segments, bufferCount: buffers.count, pageBytes: page)
                else { throw .invalidChain }
            }

            let index = queue == .transmit ? 1 : 0
            let submission = try port.submit(
                buffers, attachments: attachments, segments: segments, heldBy: actor, on: index)
            guard let number = submission else {
                throw .queueFull
            }

            #if SELFTEST_NET || SELFTEST_TCP || SITE_TEST
                injectFault = queue == .transmit && port.faultOnTransmit
            #endif
            return number
        }

        #if SELFTEST_NET || SELFTEST_TCP || SITE_TEST
            // Back on the domain stack, after publication and before it can collect the TX.
            precondition(!injectFault, "network self-test fault after transmit")
        #endif
        return result
    }

    /// The layout of `segment` of a request of `bufferCount` buffers: a buffer's bytes, or the memory
    /// entries of a buffer `holder` holds attached to `port`, which joins `attachments` and is named
    /// after every buffer.
    ///
    /// - Throws: ``VirtioError/invalidChain`` when the segment names a buffer the request does not
    ///   have, or memory entries the device would write, or of a buffer not attached to `port`.
    private static func layout(
        of segment: VirtioSegment,
        bufferCount: Int,
        attachments: inout [BufferFrames],
        on port: VirtioPort,
        heldBy holder: SlotHolder
    ) throws(VirtioError) -> ChainSegment {
        switch segment.bytes {
        case .buffer(let index, let offset, let byteCount):
            guard index < bufferCount else {
                throw .invalidChain
            }

            return ChainSegment(buffer: index, offset: offset, byteCount: byteCount, deviceWrites: segment.deviceWrites)

        case .memoryEntries(let slot):
            guard !segment.deviceWrites,
                case .buffer(let frames)? = DomainRegistry.content(of: SlotID(slot), heldBy: holder),
                frames.attachment === port
            else {
                throw .invalidChain
            }

            attachments.append(frames)
            return ChainSegment(
                buffer: bufferCount + attachments.count - 1, offset: 0,
                byteCount: DescriptorContent.memoryEntryByteCount, deviceWrites: false)
        }
    }

    /// The buffers of `parts`, each a buffer's slot `holder` holds, each once.
    ///
    /// - Throws: ``VirtioError/closed`` when `holder` does not hold one as a buffer,
    ///   ``VirtioError/invalidChain`` when one comes twice.
    private static func buffers(of parts: ChainParts, heldBy holder: SlotHolder) throws(VirtioError) -> [VirtioPort
        .GivenBuffer]
    {
        var buffers: [VirtioPort.GivenBuffer] = []

        for entry in parts.entries {
            let slot = SlotID(entry.slot)

            guard case .buffer(let frames)? = DomainRegistry.content(of: slot, heldBy: holder) else {
                throw .closed
            }

            // An attached buffer reaches the device only through its memory entries.
            guard frames.attachment == nil else {
                throw .invalidChain
            }

            guard !buffers.contains(where: { $0.slot == slot }) else {
                throw .invalidChain
            }

            buffers.append(VirtioPort.GivenBuffer(slot: slot, frames: frames))
        }

        return buffers
    }

    func collect(
        _ request: UInt64,
        from device: SlotName,
        into buffers: inout MutableSpan<ChainEntry?>
    ) -> VirtioCollect {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                return .closed
            }

            return port.collect(request, for: actor, into: &buffers)
        }
    }
}
