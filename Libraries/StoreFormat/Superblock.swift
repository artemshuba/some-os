/// Where a store starts: which root is current, and how far its objects reach.
///
/// There are two, in the store's first two blocks, and each new one goes over the older: the current
/// one is never written over, so a write cut short leaves it whole.
///
/// Part of the store's format on the disk: never move a field.
struct Superblock: Equatable, Sendable {
    /// What a superblock's block holds.
    enum Reading: Equatable {
        /// Nothing but zeros.
        case blank

        /// A whole superblock.
        case whole(Superblock)

        /// A whole superblock of a format this program does not know.
        case unsupported

        /// A part of one, which a write cut short leaves, or something else.
        case broken
    }

    /// The generation of a store that was just formatted.
    static let firstGeneration: UInt64 = 1

    /// The bytes of a superblock. The rest of its block is zero.
    static let byteCount = 96

    /// What a superblock starts with: `SWOSSTO1`, its first character in the lowest byte.
    private static let magic: UInt64 = 0x314f_5453_534f_5753

    /// The version of the store's format: what its superblocks, its log and its own objects look like.
    private static let formatVersion: UInt32 = 1

    /// Where the format's version lies, 32 bits. The magic lies before it, and 32 bits of zero after.
    private static let formatVersionOffset = 8

    /// Where the bytes kept for later lie, zero, up to the generation.
    private static let reservedOffset = 12

    /// Where the generation lies, 64 bits.
    private static let generationOffset = 16

    /// Where the store's size in blocks lies, 32 bits.
    private static let blockCountOffset = 24

    /// Where the tail lies, 32 bits.
    private static let tailOffset = 28

    /// Where the root's digest lies.
    private static let rootOffset = 32

    /// Where the SHA-256 of all the bytes before it lies. In every version of the format.
    private static let checksumOffset = 64

    /// Which superblock of the store it is, from ``firstGeneration`` up: the higher is the current one.
    let generation: UInt64

    /// How many blocks the store has, its superblocks included.
    let blockCount: Int

    /// The first block after the store's objects.
    let tail: Int

    /// The object of the store's root.
    let root: Digest

    /// The block this superblock belongs in: the other one than its predecessor's.
    var block: Int { Int(generation % UInt64(StoreGeometry.superblockCount)) }

    /// Whether a store can have these numbers: at least one object, its root, inside the store, and a
    /// generation another can follow.
    private var isPossible: Bool {
        generation >= Self.firstGeneration && generation < .max && blockCount >= StoreGeometry.minimumBlockCount
            && blockCount <= StoreGeometry.maximumBlockCount && tail > StoreGeometry.superblockCount
            && tail <= blockCount
    }

    /// The superblock of `generation`, for a store of `blockCount` blocks whose objects end before
    /// `tail` and whose root is the object of `root`.
    init(generation: UInt64, blockCount: Int, tail: Int, root: Digest) {
        self.generation = generation
        self.blockCount = blockCount
        self.tail = tail
        self.root = root
    }

    /// What the bytes of the block `block` hold.
    static func reading(_ bytes: Span<UInt8>, ofBlock block: Int) -> Reading {
        if bytes.isZero {
            return .blank
        }

        guard bytes.littleEndian(at: 0, as: UInt64.self) == magic,
            SHA256.digest(of: bytes.extracting(0..<checksumOffset)) == Digest(in: bytes, at: checksumOffset)
        else {
            return .broken
        }

        guard bytes.littleEndian(at: formatVersionOffset, as: UInt32.self) == formatVersion else {
            return .unsupported
        }

        let superblock = Superblock(
            generation: bytes.littleEndian(at: generationOffset),
            blockCount: Int(bytes.littleEndian(at: blockCountOffset, as: UInt32.self)),
            tail: Int(bytes.littleEndian(at: tailOffset, as: UInt32.self)),
            root: Digest(in: bytes, at: rootOffset)
        )

        guard superblock.isPossible, superblock.block == block,
            bytes.extracting(reservedOffset..<generationOffset).isZero
        else {
            return .broken
        }

        return .whole(superblock)
    }

    /// Stores the superblock in `bytes`, a block's.
    func store(into bytes: inout MutableSpan<UInt8>) {
        bytes.clear(0..<bytes.count)
        bytes.storeLittleEndian(Self.magic, at: 0)
        bytes.storeLittleEndian(Self.formatVersion, at: Self.formatVersionOffset)
        bytes.storeLittleEndian(generation, at: Self.generationOffset)
        bytes.storeLittleEndian(UInt32(blockCount), at: Self.blockCountOffset)
        bytes.storeLittleEndian(UInt32(tail), at: Self.tailOffset)
        root.store(into: &bytes, at: Self.rootOffset)

        let checksum = SHA256.digest(of: bytes.span.extracting(0..<Self.checksumOffset))
        checksum.store(into: &bytes, at: Self.checksumOffset)
    }
}
