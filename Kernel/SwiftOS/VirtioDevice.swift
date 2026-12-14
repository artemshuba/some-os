/// The right to drive one virtio device: to give its queue buffers, and to have them back.
///
/// A capability: only the kernel makes one, over a device it found at boot, and it cannot be copied;
/// it may be sent, which moves it. Dropping it closes it: the kernel resets the device, then takes
/// back every buffer the device still holds.
///
/// The kernel keeps the device's transport and its rings, and writes every address the device
/// reads: a buffer reaches the device only as a ``PageBuffer`` the domain gave up to a request
/// (``VirtioChain``). What a request means, an entropy request or a disk's, is the domain's own
/// code.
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

    /// Gives the device the request of `parts`. The chain they came from is dropped after: its
    /// buffers' slots are the kernel's then, or go back when the kernel refused them.
    private func submit(_ parts: ChainParts) throws(VirtioError) -> VirtioRequest {
        let number = try KernelLink.services.submit(parts, to: slot)
        return VirtioRequest(device: slot, number: number)
    }
}
