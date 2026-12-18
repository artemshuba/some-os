import Block
import StoreFormat

/// The run of a disk's blocks that a store takes: from its first one to the disk's end.
struct DiskExtent {
    /// How many sectors of the disk a block takes.
    private static var sectorsPerBlock: Int { StoreGeometry.blockByteCount / BlockRequest.sectorByteCount }

    /// The disk's first block that is the store's.
    let firstBlock: Int

    /// How many blocks are the store's: whole ones, and no more than a store can have.
    let blockCount: Int

    /// The blocks from `firstBlock` of a disk that is as `geometry` says, if a store may lie there.
    ///
    /// - Throws: ``StorageRefusal/readOnly`` and ``StorageRefusal/forgetful``. Whether the blocks are enough
    ///   is the store's to say.
    init(from firstBlock: Int, of geometry: BlockGeometry) throws(StorageRefusal) {
        guard !geometry.isReadOnly else {
            throw .readOnly
        }

        guard geometry.flushes else {
            throw .forgetful
        }

        let diskBlockCount = Int(geometry.sectorCount / UInt64(Self.sectorsPerBlock))
        self.firstBlock = firstBlock
        blockCount = min(max(0, diskBlockCount - firstBlock), StoreGeometry.maximumBlockCount)
    }

    /// The disk's sector the store's block `block` starts at.
    func sector(of block: Int) -> UInt64 {
        UInt64((firstBlock + block) * Self.sectorsPerBlock)
    }
}
