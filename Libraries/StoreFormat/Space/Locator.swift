/// Where one copy of an object lies: in blocks one after another, or in pieces that a
/// ``FragmentDescriptor`` in one block lists.
///
/// Part of the store's format on the disk: never move a bit.
struct Locator: BitwiseCopyable, Equatable, Sendable {
    /// The bits of the first block's number.
    private static let blockMask: UInt64 = 0xffff_ffff_ffff

    /// Where the number of blocks, less one, lies: 4 bits.
    private static let blockCountShift: UInt64 = 48

    /// The bits of the number of blocks, once shifted down.
    private static let blockCountMask: UInt64 = 0xf

    /// The bit that says the object has links.
    private static let linksBit: UInt64 = 0x10_0000_0000_0000

    /// The bit that says the block named is a descriptor of pieces.
    private static let fragmentsBit: UInt64 = 0x20_0000_0000_0000

    /// The bits that mean nothing, and are zero.
    private static let reservedMask: UInt64 = 0xffc0_0000_0000_0000

    /// The 64 bits the format holds. Never zero, which stands for no locator.
    let rawValue: UInt64

    /// The object's first block, or its descriptor's.
    var block: Int { Int(rawValue & Self.blockMask) }

    /// How many blocks the object takes, its seal included.
    var blockCount: Int { Int(rawValue >> Self.blockCountShift & Self.blockCountMask) + 1 }

    /// Whether the object links to others.
    var hasLinks: Bool { rawValue & Self.linksBit != 0 }

    /// Whether ``block`` is a descriptor of the object's pieces.
    var isFragmented: Bool { rawValue & Self.fragmentsBit != 0 }

    /// The blocks it names itself: the object's, or the descriptor's one.
    var blocks: Range<Int> { block..<block + (isFragmented ? 1 : blockCount) }

    /// The locator of `rawValue`; nil when that is zero, or has bits that mean nothing.
    init?(rawValue: UInt64) {
        guard rawValue != 0, rawValue & Self.reservedMask == 0 else {
            return nil
        }

        self.rawValue = rawValue
    }

    /// The `blockCount` blocks from `block`, or their descriptor in `block`.
    ///
    /// - Precondition: `block` is not 0, which no object lies in, and `blockCount` is from 1 to 16.
    init(block: Int, blockCount: Int, hasLinks: Bool, isFragmented: Bool = false) {
        precondition(block > 0 && block < StoreLayout.maximumBlockCount, "a locator names a block no store has")
        precondition(
            blockCount >= 1 && blockCount <= StoreGeometry.maximumObjectBlockCount,
            "a locator names more blocks than an object takes")

        rawValue =
            UInt64(block) | UInt64(blockCount - 1) << Self.blockCountShift | (hasLinks ? Self.linksBit : 0)
            | (isFragmented ? Self.fragmentsBit : 0)
    }
}
