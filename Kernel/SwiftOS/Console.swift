/// The right to write lines to one console channel, which the kernel shows under that channel's
/// name.
///
/// A capability: holding one is having the right, and nothing else gives it. A domain cannot make
/// one, since its initializer is the kernel's, nor copy one, since it is `~Copyable`; it may hand
/// one to another domain over a channel, and then it no longer has it. The value names a slot of
/// the kernel's, never an object, so it points into nobody's heap. Dropping it closes it.
public struct Console: ~Copyable, Transferable {
    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: SlotName) {
        self.slot = slot
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// A console carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { console, visit in visit(console.slot) }
    }

    /// Writes `line` and a line ending. The line appears whole, even when it is longer than the
    /// console's buffer; the domain's thread waits while the buffer is full.
    public func write(_ line: String) async {
        KernelLink.services.write(line, toConsole: slot)
    }
}
