/// Who holds a slot: the kernel, or one domain, typed or hardware, by its number.
///
/// Only a slot's holder may use it, move it or close it, and ending a domain closes every slot it
/// holds. A capability in a message on its way is the kernel's until it is received.
public enum SlotHolder: Hashable, Sendable {
    /// The kernel: a slot it minted and has not handed out, or one in a message on its way.
    case kernel

    /// The domain with this number.
    case domain(UInt32)
}
