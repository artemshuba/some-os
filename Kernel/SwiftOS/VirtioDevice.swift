/// The right to drive one virtio device: to give its queue buffers, and to have them back.
///
/// A capability: only the kernel makes one, over a device it found at boot, and it cannot be copied;
/// it may be sent, which moves it. Dropping it closes it: the kernel resets the device, then takes
/// back every buffer the device still holds.
///
/// The kernel keeps the device's transport and its rings, and writes every address the device
/// reads: a buffer reaches the device only as a ``PageBuffer`` the domain gave up. What a request
/// means, an entropy request or later a disk's, is the domain's own code.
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

    /// Gives `buffer` to the device, for it to read or write as `access` says, and tells the device;
    /// returns the request, whose completion returns the buffer.
    ///
    /// The buffer is the device's from here on, held by the kernel for its queue, until the device
    /// returns it.
    ///
    /// - Throws: ``VirtioError/closed`` when the domain no longer holds the device,
    ///   ``VirtioError/queueFull`` when the device's queue has no room. The buffer is dropped then,
    ///   and its pages go back.
    public func submit(_ buffer: consuming PageBuffer, for access: BufferAccess) throws(VirtioError) -> VirtioRequest {
        let number = try KernelLink.services.submit(buffer.slot, to: slot, deviceWrites: access == .deviceWrites)
        return VirtioRequest(device: slot, number: number)
    }
}
