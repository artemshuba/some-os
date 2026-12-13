/// Two transferable values travelling as one message: a request and the sender to answer it on, a
/// channel's two ends.
///
/// Take it apart by taking each half: `let sender = pair.first; let receiver = pair.second`. Frozen,
/// so that a domain may consume its halves one by one.
@frozen
public struct Pair<First: Transferable & ~Copyable, Second: Transferable & ~Copyable>: ~Copyable, Transferable {
    /// The first value.
    public var first: First

    /// The second value.
    public var second: Second

    public init(_ first: consuming First, _ second: consuming Second) {
        self.first = first
        self.second = second
    }

    /// A pair carries the capabilities of both its halves.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { pair, visit in
            First.transferWitness.visitSlots(pair.first, visit)
            Second.transferWitness.visitSlots(pair.second, visit)
        }
    }
}
