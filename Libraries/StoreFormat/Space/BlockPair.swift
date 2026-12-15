/// The two blocks that hold the two copies of one thing.
struct BlockPair: BitwiseCopyable, Equatable, Sendable {
    /// The block of the first copy.
    let primary: Int

    /// The block of the second.
    let mirror: Int
}
