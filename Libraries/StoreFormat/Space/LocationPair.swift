/// Where an object lies: its one copy, or both when the store keeps two.
///
/// Part of the store's format on the disk, 16 bytes: never change them.
struct LocationPair: BitwiseCopyable, Equatable, Sendable {
    /// The bytes of a pair.
    static let byteCount = 16

    /// Where the second locator lies in them.
    private static let mirrorOffset = 8

    /// The first copy.
    let primary: Locator

    /// The second; nil when there is one copy.
    let mirror: Locator?

    /// The copies, the first one first.
    var copies: [Locator] { [primary] + (mirror.map { [$0] } ?? []) }

    /// The copies at `primary` and `mirror`.
    init(primary: Locator, mirror: Locator? = nil) {
        self.primary = primary
        self.mirror = mirror
    }

    /// The pair at `offset` in `bytes`; nil when it is none: no first locator, two that say different
    /// things of the object, or copies that share a block.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    init?(in bytes: Span<UInt8>, at offset: Int) {
        guard let primary = Locator(rawValue: bytes.littleEndian(at: offset)) else {
            return nil
        }

        let second = bytes.littleEndian(at: offset + Self.mirrorOffset, as: UInt64.self)
        self.primary = primary

        guard second != 0 else {
            mirror = nil
            return
        }

        guard let mirror = Locator(rawValue: second), mirror.blockCount == primary.blockCount,
            mirror.hasLinks == primary.hasLinks, mirror.isFragmented == primary.isFragmented,
            !mirror.blocks.overlaps(primary.blocks)
        else {
            return nil
        }

        self.mirror = mirror
    }

    /// Stores the pair at `offset` in `bytes`.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    func store(into bytes: inout MutableSpan<UInt8>, at offset: Int) {
        bytes.storeLittleEndian(primary.rawValue, at: offset)
        bytes.storeLittleEndian(mirror?.rawValue ?? 0, at: offset + Self.mirrorOffset)
    }
}
