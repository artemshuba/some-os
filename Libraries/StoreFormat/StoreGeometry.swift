/// The sizes the store's format is built from. Part of the store's format on the disk: never change
/// them.
public enum StoreGeometry {
    /// The bytes of a block, what a store reads and writes at a time: a page, so that a buffer's pages
    /// go to the disk as they are.
    public static let blockByteCount = 4096

    /// The most blocks one object takes: what one buffer holds.
    public static let maximumObjectBlockCount = 16

    /// The blocks at a store's start that hold the first copies of its publications. The second copies lie
    /// at its end.
    public static let publicationSlotCount = 3

    /// The most blocks a store has, 2^48: what the place of an object can say.
    public static let maximumBlockCount = 0x1_0000_0000_0000

    /// The most bytes an object without links takes: what the store adds after it has room in its last
    /// block.
    public static var maximumObjectByteCount: Int { maximumObjectBlockCount * blockByteCount - ObjectSeal.byteCount }

    /// How many blocks `byteCount` bytes take.
    public static func blockCount(for byteCount: Int) -> Int {
        (byteCount + blockByteCount - 1) / blockByteCount
    }
}
