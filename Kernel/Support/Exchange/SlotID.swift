/// The name of one slot of a ``SlotTable``: its index, and the generation it had when it was named.
///
/// A capability holds one. Closing a slot moves its generation on, so an old name no longer finds
/// it, even after its index has been given to a new slot.
public struct SlotID: Hashable, Sendable, BitwiseCopyable {
    /// Where the slot is in its table.
    public let index: UInt32

    /// The slot's generation when this name was given out.
    public let generation: UInt32

    public init(index: UInt32, generation: UInt32) {
        self.index = index
        self.generation = generation
    }
}
