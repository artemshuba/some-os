import Drivers
import Support
import SwiftOS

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

            return port.agreedFeatures().rawValue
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

    func submit(_ parts: ChainParts, to device: SlotName) throws(VirtioError) -> UInt64 {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(VirtioError) in
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                throw .closed
            }

            let buffers = try Self.buffers(of: parts, heldBy: actor)

            // The kernel's own record of each buffer's size, not the domain's, bounds the segments.
            let segments = parts.segments.map {
                ChainSegment(
                    buffer: $0.buffer, offset: $0.offset, byteCount: $0.byteCount, deviceWrites: $0.deviceWrites)
            }

            do {
                try ChainLayout.check(segments, bufferByteCounts: buffers.map { $0.frames.byteCount })
            } catch {
                throw .invalidChain
            }

            guard let number = port.submit(buffers, segments: segments, heldBy: actor) else {
                throw .queueFull
            }

            return number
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

            guard !buffers.contains(where: { $0.slot == slot }) else {
                throw .invalidChain
            }

            buffers.append(VirtioPort.GivenBuffer(slot: slot, frames: frames))
        }

        return buffers
    }

    func collect(_ request: UInt64, from device: SlotName) -> VirtioCollect {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                return .closed
            }

            return port.collect(request, for: actor)
        }
    }
}
