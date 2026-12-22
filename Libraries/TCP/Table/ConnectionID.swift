/// A connection of a ``ConnectionTable``, from the moment the table names it until it is released.
public struct ConnectionID: Equatable, Sendable, BitwiseCopyable {
    /// Where the connection lies.
    let slot: Int32

    /// How many connections have lain there before.
    let generation: UInt32

    /// A number below the table's ``TableLimits/connectionCount`` that no other connection of the table
    /// has until this one is released: an index for what its owner keeps of it.
    public var place: Int { Int(slot) }
}
