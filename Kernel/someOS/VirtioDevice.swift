/// The right to drive one virtio device: to give its queue buffers, and to have them back.
///
/// A capability: only the kernel makes one, over a device it found at boot, and it cannot be copied;
/// it may be sent, which moves it. Dropping it closes it: the kernel resets the device, then takes
/// back every buffer the device still holds.
///
/// The kernel keeps the device's transport and its rings, and writes every address the device
/// reads: a buffer reaches the device only as a ``PageBuffer`` the domain gave up to a request
/// (``VirtioChain``), or attached to the device (``AttachedBuffer``), whose memory entries the
/// kernel writes. What a request means, an entropy request, a disk's or a GPU's command, is the
/// domain's own code.
public struct VirtioDevice: ~Copyable, Transferable {
    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: SlotName) {
        self.slot = slot
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// A device carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { device, visit in visit(device.slot) }
    }

    /// The features the device and the kernel agreed on when the kernel set it up: those the
    /// device offered of the ones the kernel accepts for its type.
    ///
    /// - Throws: ``VirtioError/closed`` when the domain no longer holds the device.
    public func features() throws(VirtioError) -> NegotiatedFeatures {
        NegotiatedFeatures(rawValue: try KernelLink.services.features(of: slot))
    }

    /// Reads the 32-bit field `offset` bytes into the device's configuration, which its type lays
    /// out (virtio 1.3, 5): the kernel reads it, around the device's configuration generation.
    ///
    /// - Throws: ``VirtioError/closed`` when the domain no longer holds the device,
    ///   ``VirtioError/outsideConfiguration`` when the device has no such field, 4 bytes aligned,
    ///   ``VirtioError/unstableConfiguration`` when the device kept changing it.
    public func configuration(at offset: Int, as type: UInt32.Type) throws(VirtioError) -> UInt32 {
        UInt32(truncatingIfNeeded: try KernelLink.services.readConfiguration(of: slot, at: offset, wordCount: 1))
    }

    /// Reads the 64-bit field `offset` bytes into the device's configuration, whole: never half
    /// before a change and half after (virtio 1.3, 2.5.1). Throws as
    /// ``configuration(at:as:)-(_,UInt32.Type)`` does.
    public func configuration(at offset: Int, as type: UInt64.Type) throws(VirtioError) -> UInt64 {
        try KernelLink.services.readConfiguration(of: slot, at: offset, wordCount: 2)
    }

    /// Attaches `buffer` to the device: the device may read it from here on, whenever a request
    /// names its memory entries (``VirtioChain/deviceReadsMemoryEntries(of:)``), until it is reset.
    /// The domain keeps drawing into it.
    ///
    /// - Throws: ``VirtioError/closed`` when the domain no longer holds the device or the buffer. The
    ///   buffer is dropped then, and its pages go back.
    public func attach(_ buffer: consuming PageBuffer) throws(VirtioError) -> AttachedBuffer {
        try KernelLink.services.attach(buffer.slot, to: slot)
        return AttachedBuffer(buffer)
    }

    /// Gives the device `chain`, a request it only reads, and tells the device; returns the request,
    /// whose completion returns the buffers.
    ///
    /// The buffers are the device's from here on, held by the kernel for its queue, until the device
    /// returns them.
    ///
    /// - Throws: ``VirtioError/closed`` when the domain no longer holds the device or a buffer,
    ///   ``VirtioError/invalidChain`` when the kernel refuses the request's layout,
    ///   ``VirtioError/queueFull`` when the device's queue has no room. The request is dropped then,
    ///   and its pages go back.
    public func submit(_ chain: consuming VirtioChain) throws(VirtioError) -> VirtioRequest {
        try submit(chain.parts)
    }

    /// Gives the device `chain`, a request whose last segments it writes, as
    /// ``submit(_:)-(VirtioChain)`` does.
    public func submit(_ chain: consuming VirtioWritableChain) throws(VirtioError) -> VirtioRequest {
        try submit(chain.parts)
    }

    /// Posts a device-readable frame. Only the transmit direction accepts this chain.
    public func submit(_ chain: consuming VirtioChain, on queue: NetworkQueue) throws(VirtioError) -> VirtioRequest {
        try submit(chain.parts, on: queue)
    }

    /// Posts a writable segment on a network queue. The kernel checks its direction.
    public func submit(_ chain: consuming VirtioWritableChain, on queue: NetworkQueue) throws(VirtioError)
        -> VirtioRequest
    {
        try submit(chain.parts, on: queue)
    }

    /// The network interface's six octets packed most significant first.
    public func networkAddress() throws(VirtioError) -> UInt64 {
        try KernelLink.services.networkAddress(of: slot)
    }

    private func submit(_ parts: ChainParts, on queue: NetworkQueue? = nil) throws(VirtioError) -> VirtioRequest {
        let number = try KernelLink.services.submit(parts, to: slot, on: queue)
        return VirtioRequest(device: slot, number: number, bufferCount: parts.entries.count)
    }
}
