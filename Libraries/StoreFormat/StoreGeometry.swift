/// The sizes the store's format is built from. Part of the store's format on the disk: never change
/// them.
public enum StoreGeometry {
    /// The bytes of a block, what a store reads and writes at a time: a page, so that a buffer's pages
    /// go to the disk as they are.
    public static let blockByteCount = 4096

    /// The most blocks one object takes: what one buffer holds.
    public static let maximumObjectBlockCount = 16

    /// The blocks at the store's start that hold its superblocks.
    public static let superblockCount = 2

    /// The fewest blocks a store has: its superblocks, and one object.
    public static let minimumBlockCount = 3

    /// The most blocks a store has, 4 MiB: the index of its objects lies in memory.
    public static let maximumBlockCount = 1024

    /// The most bytes one object takes.
    public static var maximumObjectByteCount: Int { maximumObjectBlockCount * blockByteCount }

    /// How many blocks `byteCount` bytes take.
    public static func blockCount(for byteCount: Int) -> Int {
        (byteCount + blockByteCount - 1) / blockByteCount
    }
}
