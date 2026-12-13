/// A type whose values may travel over a channel from one domain to another.
///
/// A value is moved, never shared: what was sent is gone from the sender. Plain data conforms by
/// saying so, `struct Reading: Transferable, BitwiseCopyable { … }`, and the compiler checks that it
/// holds no reference; capabilities and ``Pair`` conform here. Nothing else can, because the witness
/// it needs is made only by this module (``TransferWitness``).
public protocol Transferable: ~Copyable, Sendable {
    /// The proof that the type may travel, and how to find its capabilities.
    static var transferWitness: TransferWitness<Self> { get }
}

extension Transferable where Self: BitwiseCopyable {
    /// Plain data carries no capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { _, _ in }
    }
}
