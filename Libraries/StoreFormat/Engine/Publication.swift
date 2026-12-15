/// Where a store starts: one state of all of it, made current by writing this into its two blocks.
///
/// Each takes the slot of the one before the last, so a write cut short leaves the last one and its
/// predecessor whole. A client's commit publishes new revisions; making room publishes the same ones
/// over other maps and less history.
///
/// Part of the store's format on the disk: never move a field.
struct Publication: Equatable, Sendable {
    /// What a publication's block holds.
    enum Reading: Equatable {
        /// Nothing but zeros.
        case blank

        /// A whole publication.
        case whole(Publication)

        /// A whole publication, or superblock, of a format this program does not know.
        case unsupported

        /// A part of one, which a write cut short leaves, or something else.
        case broken
    }

    /// The generation of a store that was just formatted.
    static let firstGeneration: UInt64 = 1

    /// The version of the store's format.
    static let formatVersion: UInt32 = 2

    /// What a publication starts with, as a superblock of every version does: `SWOSSTO1`, its first
    /// character in the lowest byte.
    private static let magic: UInt64 = 0x314f_5453_534f_5753

    /// Where the format's version lies, 32 bits. 32 bits of zero follow it.
    private static let versionOffset = 8

    /// Where the bytes kept for later lie, zero, up to the generation.
    private static let reservedOffset = 12

    /// Where the generation lies, 64 bits.
    private static let generationOffset = 16

    /// Where the store's size in blocks lies, 64 bits.
    private static let blockCountOffset = 24

    /// Where the digest of the current heads lies.
    private static let headsDigestOffset = 32

    /// Where the SHA-256 of all the bytes before it lies, in every version of the format.
    private static let commonChecksumOffset = 64

    /// Where the places of the current heads lie.
    private static let headsPlacesOffset = 96

    /// Where the number of free blocks lies, 64 bits.
    private static let freeBlockCountOffset = 112

    /// Where the number of blocks the last walk left free lies, 64 bits.
    private static let sweptFreeBlockCountOffset = 120

    /// Where the top map's entry lies.
    private static let mapOffset = 128

    /// Where the checksum of the publication before lies.
    private static let predecessorOffset = 168

    /// Where the generation of the current state lies, 64 bits.
    private static let stateGenerationOffset = 200

    /// Where the generation of the state before lies, 64 bits, zero when there is none.
    private static let previousGenerationOffset = 208

    /// Where the heads of the state before lie, a digest and its places.
    private static let previousHeadsOffset = 216

    /// Where the tree of histories lies, a digest and its places.
    private static let historiesOffset = 264

    /// Where the SHA-256 of all the bytes before it lies.
    private static let checksumOffset = 312

    /// Where the rest of the block starts, all zero.
    private static let endOffset = 344

    /// Which publication of the store it is, from ``firstGeneration`` up: the highest is the current one.
    let generation: UInt64

    /// How many blocks the store has.
    let blockCount: Int

    /// How many blocks of the pool its maps say are free.
    let freeBlockCount: Int

    /// How many were free when the last walk had made room, or when the store was formatted.
    let sweptFreeBlockCount: Int

    /// What it says of the top map.
    let map: MapEntry

    /// The checksum of the publication before it; nil for the first.
    let predecessor: Digest?

    /// The collections' newest revisions.
    let state: UserState

    /// Those before the last commit; nil before the first.
    let previousState: UserState?

    /// The tree of the collections' histories; nil when no collection keeps one.
    let histories: StoredLink?

    /// The slot it belongs in.
    var slot: Int { Int(generation % UInt64(StoreLayout.slotCount)) }

    /// The SHA-256 that its successor names it by.
    var checksum: Digest {
        var bytes = [UInt8](repeating: 0, count: StoreGeometry.blockByteCount)
        var span = bytes.mutableSpan
        store(into: &span)
        return Digest(in: bytes.span, at: Self.checksumOffset)
    }

    /// Whether a store can have these numbers.
    private var isPossible: Bool {
        generation >= Self.firstGeneration && generation < .max && state.generation >= Self.firstGeneration
            && state.generation <= generation && (predecessor == nil) == (generation == Self.firstGeneration)
            && (previousState == nil) == (state.generation == Self.firstGeneration)
            && previousState.map { $0.generation >= Self.firstGeneration && $0.generation < state.generation }
                ?? true
    }

    // MARK: - Reading and storing

    /// What the bytes of a block of slot `slot` hold.
    static func reading(_ bytes: Span<UInt8>, ofSlot slot: Int) -> Reading {
        if bytes.isZero {
            return .blank
        }

        guard bytes.littleEndian(at: 0, as: UInt64.self) == magic,
            SHA256.digest(of: bytes.extracting(0..<commonChecksumOffset))
                == Digest(in: bytes, at: commonChecksumOffset)
        else {
            return .broken
        }

        guard bytes.littleEndian(at: versionOffset, as: UInt32.self) == formatVersion else {
            return .unsupported
        }

        guard SHA256.digest(of: bytes.extracting(0..<checksumOffset)) == Digest(in: bytes, at: checksumOffset),
            bytes.extracting(reservedOffset..<generationOffset).isZero, bytes.extracting(endOffset...).isZero,
            let publication = try? Publication(in: bytes), publication.isPossible, publication.slot == slot
        else {
            return .broken
        }

        return .whole(publication)
    }

    /// Stores the publication in `bytes`, a block's.
    func store(into bytes: inout MutableSpan<UInt8>) {
        bytes.clear(0..<bytes.count)
        bytes.storeLittleEndian(Self.magic, at: 0)
        bytes.storeLittleEndian(Self.formatVersion, at: Self.versionOffset)
        bytes.storeLittleEndian(generation, at: Self.generationOffset)
        bytes.storeLittleEndian(UInt64(blockCount), at: Self.blockCountOffset)
        state.heads.digest.store(into: &bytes, at: Self.headsDigestOffset)

        let common = SHA256.digest(of: bytes.span.extracting(0..<Self.commonChecksumOffset))
        common.store(into: &bytes, at: Self.commonChecksumOffset)

        state.heads.places.store(into: &bytes, at: Self.headsPlacesOffset)
        bytes.storeLittleEndian(UInt64(freeBlockCount), at: Self.freeBlockCountOffset)
        bytes.storeLittleEndian(UInt64(sweptFreeBlockCount), at: Self.sweptFreeBlockCountOffset)
        map.store(into: &bytes, at: Self.mapOffset)
        (predecessor ?? .zero).store(into: &bytes, at: Self.predecessorOffset)
        bytes.storeLittleEndian(state.generation, at: Self.stateGenerationOffset)
        bytes.storeLittleEndian(previousState?.generation ?? 0, at: Self.previousGenerationOffset)
        previousState?.heads.store(into: &bytes, at: Self.previousHeadsOffset)
        histories?.store(into: &bytes, at: Self.historiesOffset)

        let checksum = SHA256.digest(of: bytes.span.extracting(0..<Self.checksumOffset))
        checksum.store(into: &bytes, at: Self.checksumOffset)
    }

    // MARK: - What may follow

    /// Whether this one can have come right after `before`: it names it, and its states are the same, or
    /// those of one commit more.
    func follows(_ before: Publication) -> Bool {
        guard generation == before.generation + 1, blockCount == before.blockCount,
            predecessor == before.checksum
        else {
            return false
        }

        if state.generation == generation {
            return previousState == before.state
        }

        return state == before.state && previousState == before.previousState
    }
}

/// Taking a publication out of its bytes.
extension Publication {
    /// The fields of `bytes`, whose checksums fit.
    ///
    /// - Throws: ``ObjectError/damaged`` when one is none.
    private init(in bytes: Span<UInt8>) throws(ObjectError) {
        let size = bytes.littleEndian(at: Self.blockCountOffset, as: UInt64.self)
        let free = bytes.littleEndian(at: Self.freeBlockCountOffset, as: UInt64.self)
        let sweptFree = bytes.littleEndian(at: Self.sweptFreeBlockCountOffset, as: UInt64.self)
        let predecessor = Digest(in: bytes, at: Self.predecessorOffset)
        let previousGeneration = bytes.littleEndian(at: Self.previousGenerationOffset, as: UInt64.self)
        let previousHeads = try StoredLink.optional(in: bytes, at: Self.previousHeadsOffset)

        guard let heads = LocationPair(in: bytes, at: Self.headsPlacesOffset), free <= size, sweptFree <= size,
            size <= UInt64(StoreLayout.maximumBlockCount), (previousGeneration == 0) == (previousHeads == nil)
        else {
            throw .damaged
        }

        self.init(
            generation: bytes.littleEndian(at: Self.generationOffset),
            blockCount: Int(size),
            freeBlockCount: Int(free),
            sweptFreeBlockCount: Int(sweptFree),
            map: try MapEntry(in: bytes, at: Self.mapOffset),
            predecessor: predecessor == .zero ? nil : predecessor,
            state: UserState(
                generation: bytes.littleEndian(at: Self.stateGenerationOffset),
                heads: StoredLink(digest: Digest(in: bytes, at: Self.headsDigestOffset), places: heads)),
            previousState: previousHeads.map { UserState(generation: previousGeneration, heads: $0) },
            histories: try StoredLink.optional(in: bytes, at: Self.historiesOffset)
        )
    }
}
