/// The marks of one zone's blocks, two bits each: in memory, or in a block of each of the store's two
/// bitmaps.
///
/// Part of the store's format on the disk, though what lies there is of no use to another walk: never
/// move a field.
struct MarkPage: Sendable {
    /// Which of the two bitmaps a block is of.
    private enum Plane: Int {
        /// The one that has a bit for each block where something lies.
        case occupied = 0

        /// The one that has a bit for each block whose mark is not final.
        case open = 1
    }

    /// The bits of a word.
    static let wordBitCount = 64

    /// The words of one bitmap: a bit for each block of a zone.
    static let wordCount = 504

    /// What each block starts with: `SWOSBIT2`, its first character in the lowest byte.
    private static let magic: UInt64 = 0x3254_4942_534f_5753

    /// Where the zone's number lies, 64 bits, after the magic.
    private static let zoneOffset = 8

    /// Where the number of the walk lies that wrote the block, 64 bits.
    private static let passOffset = 16

    /// Where it lies which bitmap the block is of, 64 bits.
    private static let planeOffset = 24

    /// Where the SHA-256 lies of the bytes before it and the bits after it.
    private static let checksumOffset = 32

    /// Where the bits start.
    private static let bitsOffset = 64

    /// The bytes of a word.
    private static let wordByteCount = 8

    /// The zone.
    let zone: Int

    /// A bit for each block that is ``BlockMark/protected`` or ``BlockMark/tentative``, the first block's
    /// the lowest.
    private(set) var occupied = [UInt64](repeating: 0, count: wordCount)

    /// A bit for each block that is ``BlockMark/pending`` or ``BlockMark/tentative``.
    private var open = [UInt64](repeating: 0, count: wordCount)

    /// Whether every mark is final: none pending, none tentative.
    var isSettled: Bool { open.allSatisfy { $0 == 0 } }

    /// The zone `zone` with no block marked.
    init(zone: Int) {
        self.zone = zone
    }

    /// Reads the marks of the zone `zone` of the store of `layout` that walk `pass` wrote.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` when a block holds anything else, and
    ///   ``StoreFailure/medium``.
    init<Medium: StoreMedium & ~Copyable>(
        zone: Int,
        pass: UInt64,
        in layout: StoreLayout,
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        self.zone = zone
        occupied = try await Self.bits(of: .occupied, zone: zone, pass: pass, in: layout, on: medium)
        open = try await Self.bits(of: .open, zone: zone, pass: pass, in: layout, on: medium)
    }

    // MARK: - Marks

    /// The mark of the zone's block `bit`.
    subscript(bit: Int) -> BlockMark {
        get {
            let mask: UInt64 = 1 << (bit % Self.wordBitCount)
            let isOccupied = occupied[bit / Self.wordBitCount] & mask != 0
            let isOpen = open[bit / Self.wordBitCount] & mask != 0

            switch (isOccupied, isOpen) {
            case (false, false): return .unseen
            case (false, true): return .pending
            case (true, false): return .protected
            case (true, true): return .tentative
            }
        }
        set {
            let word = bit / Self.wordBitCount
            let mask: UInt64 = 1 << (bit % Self.wordBitCount)
            occupied[word] &= ~mask
            open[word] &= ~mask

            if newValue == .protected || newValue == .tentative {
                occupied[word] |= mask
            }

            if newValue == .pending || newValue == .tentative {
                open[word] |= mask
            }
        }
    }

    /// The first pending block from `bit` on; nil when none is.
    func firstPending(from bit: Int) -> Int? {
        var word = bit / Self.wordBitCount
        var skipped = bit % Self.wordBitCount

        while word < Self.wordCount {
            let pending = (open[word] & ~occupied[word]) >> skipped

            guard pending == 0 else {
                return word * Self.wordBitCount + skipped + pending.trailingZeroBitCount
            }

            word += 1
            skipped = 0
        }

        return nil
    }

    /// Makes every tentative block protected.
    ///
    /// - Precondition: No block is pending.
    mutating func acceptTentative() {
        precondition(firstPending(from: 0) == nil, "a revision is kept whose links were not all followed")

        for word in open.indices {
            open[word] = 0
        }
    }

    /// Makes every block that is tentative or pending unseen again.
    mutating func rejectTentative() {
        for word in open.indices {
            occupied[word] &= ~open[word]
            open[word] = 0
        }
    }

    // MARK: - On the disk

    /// Writes the marks where the store of `layout` has a place for them, as walk `pass`.
    ///
    /// - Throws: ``StoreFailure/medium``.
    func write<Medium: StoreMedium & ~Copyable>(
        pass: UInt64,
        in layout: StoreLayout,
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        for (plane, bits) in [(Plane.occupied, occupied), (.open, open)] {
            var buffer = try medium.makeBuffer(blockCount: 1)

            buffer.withMutableBytes { bytes in
                bytes.storeLittleEndian(Self.magic, at: 0)
                bytes.storeLittleEndian(UInt64(zone), at: Self.zoneOffset)
                bytes.storeLittleEndian(pass, at: Self.passOffset)
                bytes.storeLittleEndian(UInt64(plane.rawValue), at: Self.planeOffset)

                for word in bits.indices {
                    bytes.storeLittleEndian(bits[word], at: Self.bitsOffset + word * Self.wordByteCount)
                }

                Self.checksum(of: bytes.span).store(into: &bytes, at: Self.checksumOffset)
            }

            _ = try await medium.write(buffer, at: layout.scratchBlock(plane: plane.rawValue, zone: zone))
        }
    }

    /// The bits of `plane` that walk `pass` wrote of the zone `zone`.
    private static func bits<Medium: StoreMedium & ~Copyable>(
        of plane: Plane,
        zone: Int,
        pass: UInt64,
        in layout: StoreLayout,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> [UInt64] {
        let block = layout.scratchBlock(plane: plane.rawValue, zone: zone)
        let buffer = try await medium.read(block, into: try medium.makeBuffer(blockCount: 1))

        let bits: [UInt64]? = buffer.withBytes { bytes in
            guard bytes.littleEndian(at: 0, as: UInt64.self) == magic,
                bytes.littleEndian(at: zoneOffset, as: UInt64.self) == UInt64(zone),
                bytes.littleEndian(at: passOffset, as: UInt64.self) == pass,
                bytes.littleEndian(at: planeOffset, as: UInt64.self) == UInt64(plane.rawValue),
                checksum(of: bytes) == Digest(in: bytes, at: checksumOffset)
            else {
                return nil
            }

            return (0..<wordCount).map { bytes.littleEndian(at: bitsOffset + $0 * wordByteCount) }
        }

        guard let bits else {
            throw .damaged(block: block)
        }

        return bits
    }

    /// The SHA-256 of a block of a bitmap, without the bytes it lies in.
    private static func checksum(of bytes: Span<UInt8>) -> Digest {
        var hash = SHA256()
        hash.update(with: bytes.extracting(0..<checksumOffset))
        hash.update(with: bytes.extracting(bitsOffset...))
        return hash.finish()
    }
}
