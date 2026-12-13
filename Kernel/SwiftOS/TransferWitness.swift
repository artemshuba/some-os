/// The proof that a type may travel in a message, and how to find the capabilities in a value of it.
///
/// Only this module makes one: its initializer is `package`, and domains are built outside the
/// package. So the only transferable types are plain data, which the compiler proves holds no
/// reference (``Transferable``'s default for `BitwiseCopyable`), this module's capabilities, and its
/// combinators of them (``Pair``). A message therefore never points into the heap of the domain that
/// sent it.
public struct TransferWitness<Value: ~Copyable>: Sendable {
    /// Calls its second argument with the slot of every capability in the value, in order.
    package let visitSlots: @Sendable (borrowing Value, (SlotName) -> Void) -> Void

    package init(visitSlots: @escaping @Sendable (borrowing Value, (SlotName) -> Void) -> Void) {
        self.visitSlots = visitSlots
    }
}
