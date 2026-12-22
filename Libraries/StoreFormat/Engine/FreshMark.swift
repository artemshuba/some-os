/// What whoever makes a disk image writes into an extent's first block, to say that the extent is new
/// and a store may be made in it.
///
/// Zeros alone do not say so: a disk whose first blocks were lost has them too. The mark lies where a
/// later publication will, and is cleared once the store's first one is durable.
///
/// Part of the store's format on the disk: never move a field.
public struct FreshMark: Equatable, Sendable {
    /// The block it lies in, from the extent's first.
    public static let block = 0

    /// What a mark starts with: `SWOSNEW2`, its first character in the lowest byte.
    private static let magic: UInt64 = 0x3257_454e_534f_5753

    /// Where the version of the format it is for lies, 32 bits.
    private static let versionOffset = 8

    /// Where the bytes of a block lie, 32 bits.
    private static let blockByteCountOffset = 12

    /// Where the extent's first block on its disk lies, 64 bits.
    private static let firstBlockOffset = 16

    /// Where the extent's size in blocks lies, 64 bits.
    private static let blockCountOffset = 24

    /// Where the SHA-256 of all the bytes before it lies.
    private static let checksumOffset = 32

    /// The extent's first block, counted from its disk's.
    let firstBlock: Int

    /// How many blocks the extent has.
    let blockCount: Int

    /// The mark of an extent of `blockCount` blocks from block `firstBlock` of its disk on.
    public init(firstBlock: Int, blockCount: Int) {
        self.firstBlock = firstBlock
        self.blockCount = blockCount
    }

    /// Whether `bytes`, a block's, hold a whole mark, of whatever extent.
    static func isAny(_ bytes: Span<UInt8>) -> Bool {
        bytes.littleEndian(at: 0, as: UInt64.self) == magic
            && SHA256.digest(of: bytes.extracting(0..<checksumOffset)) == Digest(in: bytes, at: checksumOffset)
    }

    /// Whether `bytes`, a block's, hold this mark.
    func isIn(_ bytes: Span<UInt8>) -> Bool {
        var expected = [UInt8](repeating: 0, count: bytes.count)
        var span = expected.mutableSpan
        store(into: &span)

        for index in bytes.indices where bytes[index] != expected[index] {
            return false
        }

        return true
    }

    /// Stores the mark in `bytes`, a block's.
    public func store(into bytes: inout MutableSpan<UInt8>) {
        bytes.clear(0..<bytes.count)
        bytes.storeLittleEndian(Self.magic, at: 0)
        bytes.storeLittleEndian(Publication.formatVersion, at: Self.versionOffset)
        bytes.storeLittleEndian(UInt32(StoreGeometry.blockByteCount), at: Self.blockByteCountOffset)
        bytes.storeLittleEndian(UInt64(firstBlock), at: Self.firstBlockOffset)
        bytes.storeLittleEndian(UInt64(blockCount), at: Self.blockCountOffset)

        let checksum = SHA256.digest(of: bytes.span.extracting(0..<Self.checksumOffset))
        checksum.store(into: &bytes, at: Self.checksumOffset)
    }
}
