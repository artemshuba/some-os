/// Where an object lies in a store. Small, since the index holds one for every object.
struct StoreExtent: BitwiseCopyable, Equatable, Sendable {
    /// The object's first block.
    private let firstBlock: UInt32

    /// How many blocks it takes.
    private let blocks: UInt32

    /// The object's first block.
    var block: Int { Int(firstBlock) }

    /// How many blocks the object takes.
    var blockCount: Int { Int(blocks) }

    /// The `blockCount` blocks from `block`.
    init(block: Int, blockCount: Int) {
        firstBlock = UInt32(block)
        blocks = UInt32(blockCount)
    }
}
