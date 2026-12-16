/// The right to take pages of memory, up to a number the kernel set: a domain's quota for page
/// buffers.
///
/// A capability: only the kernel makes one, and it cannot be copied; it may be sent, which moves
/// it. Every buffer taken from it counts against it until the buffer is dropped, by whoever holds
/// it then, or ends with its holder; dropping the allowance itself leaves its buffers as they are.
public struct PageAllowance: ~Copyable, Transferable {
    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: SlotName) {
        self.slot = slot
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// An allowance carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { allowance, visit in visit(allowance.slot) }
    }

    /// A new buffer of `pages` pages, each zeroed, the calling domain's.
    ///
    /// - Throws: ``PageError/invalidPageCount`` for fewer than one page,
    ///   ``PageError/allowanceExhausted`` when the allowance has fewer left, ``PageError/outOfFrames``
    ///   when the machine has no free run that long, ``PageError/outOfSlots`` when the domain cannot
    ///   hold another capability, ``PageError/closed`` when the domain no longer holds the allowance.
    public func take(pages: Int) throws(PageError) -> PageBuffer {
        guard pages >= 1 else {
            throw .invalidPageCount
        }

        let taken = try KernelLink.services.takePages(pages, from: slot)
        return PageBuffer(slot: taken.slot, base: taken.base, byteCount: taken.byteCount)
    }

    /// A second capability over the same allowance, the calling domain's: both count against the one
    /// number of pages. For a part of the domain that outlives the borrow of its grant.
    ///
    /// - Throws: ``PageError/outOfSlots`` when the domain cannot hold another capability,
    ///   ``PageError/closed`` when it no longer holds the allowance.
    public func duplicate() throws(PageError) -> PageAllowance {
        PageAllowance(slot: try KernelLink.services.duplicateAllowance(slot))
    }
}
