/// What is said of an allocation map from above it: which version is meant, and how many blocks are
/// free under it.
///
/// Part of the store's format on the disk, 40 bytes: never change them.
enum MapEntry: BitwiseCopyable, Equatable, Sendable {
    /// Nothing was ever stored under the map, and it was never written.
    case initial

    /// The version in slot `slot`, whose block has the SHA-256 `digest`, with `freeBlockCount` blocks
    /// free under it.
    case written(slot: Int, freeBlockCount: Int, digest: Digest)

    /// The bytes of an entry.
    static let byteCount = 40

    /// Where the digest lies in them, after a word of 64 bits.
    private static let digestOffset = 8

    /// The word's bits of the free count.
    private static let freeMask: UInt64 = 0x1_ffff_ffff_ffff

    /// Where the slot lies in the word. The bits above it are zero.
    private static let slotShift: UInt64 = 49

    /// The slot the version is in; nil when none was written.
    var slot: Int? {
        guard case .written(let slot, _, _) = self else {
            return nil
        }

        return slot
    }

    /// The entry at `offset` in `bytes`.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    /// - Throws: ``ObjectError/damaged`` when it is none.
    init(in bytes: Span<UInt8>, at offset: Int) throws(ObjectError) {
        if bytes.extracting(offset..<offset + Self.byteCount).isZero {
            self = .initial
            return
        }

        let word = bytes.littleEndian(at: offset, as: UInt64.self)
        let digest = Digest(in: bytes, at: offset + Self.digestOffset)

        guard word >> Self.slotShift < UInt64(StoreLayout.slotCount), digest != .zero else {
            throw .damaged
        }

        self = .written(
            slot: Int(word >> Self.slotShift), freeBlockCount: Int(word & Self.freeMask), digest: digest)
    }

    /// Stores the entry at `offset` in `bytes`.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    func store(into bytes: inout MutableSpan<UInt8>, at offset: Int) {
        switch self {
        case .initial:
            bytes.clear(offset..<offset + Self.byteCount)
        case .written(let slot, let freeBlockCount, let digest):
            bytes.storeLittleEndian(UInt64(slot) << Self.slotShift | UInt64(freeBlockCount), at: offset)
            digest.store(into: &bytes, at: offset + Self.digestOffset)
        }
    }

    /// How many blocks are free under the map `place` this entry stands for.
    func freeBlockCount(of place: MapPlace, in layout: StoreLayout) -> Int {
        switch self {
        case .initial:
            return layout.initialFreeBlockCount(of: place)
        case .written(_, let freeBlockCount, _):
            return freeBlockCount
        }
    }
}
