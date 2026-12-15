/// One allocation map: a zone's, with a bit for each block, or one above, with an entry for each map
/// under it.
///
/// Part of the store's format on the disk, one block: never move a field.
struct AllocationMap: Sendable {
    /// What a map starts with: `SWOSMAP2`, its first character in the lowest byte.
    private static let magic: UInt64 = 0x3250_414d_534f_5753

    /// Where the store's size in blocks lies, 64 bits, after the magic.
    private static let blockCountOffset = 8

    /// Where the map's level lies, 64 bits.
    private static let levelOffset = 16

    /// Where its number in the level lies, 64 bits.
    private static let indexOffset = 24

    /// Where the number of its blocks or entries lies, 64 bits.
    private static let childCountOffset = 32

    /// Where the bytes kept for later lie, zero, up to the body.
    private static let reservedOffset = 40

    /// Where the bits or the entries start.
    private static let bodyOffset = 64

    /// A byte of eight blocks in use.
    private static let fullByte: UInt8 = 0xff

    /// Which map it is.
    let place: MapPlace

    /// How many blocks or maps it is for.
    let childCount: Int

    /// The whole block.
    private(set) var bytes: [UInt8]

    /// The SHA-256 of the block, which the entry above holds.
    var digest: Digest { SHA256.digest(of: bytes.span) }

    /// How many blocks its zone has free. A map above a zone's knows it only through its entries.
    var zoneFreeBlockCount: Int {
        var occupied = 0

        for index in Self.bodyOffset..<bytes.count {
            occupied += bytes[index].nonzeroBitCount
        }

        return StoreLayout.zoneBlockCount - occupied
    }

    /// The map `place` of a store nothing was stored in: in a zone every block outside the pool is in
    /// use, the ones past the store's end with them.
    init(initial place: MapPlace, in layout: StoreLayout) {
        self.place = place
        childCount = layout.childCount(of: place)

        var header = [UInt8](repeating: 0, count: StoreGeometry.blockByteCount)
        var span = header.mutableSpan
        span.storeLittleEndian(Self.magic, at: 0)
        span.storeLittleEndian(UInt64(layout.blockCount), at: Self.blockCountOffset)
        span.storeLittleEndian(UInt64(place.level), at: Self.levelOffset)
        span.storeLittleEndian(UInt64(place.index), at: Self.indexOffset)
        span.storeLittleEndian(UInt64(childCount), at: Self.childCountOffset)
        bytes = header

        if place.level == 0 {
            let free = Self.freeBits(of: place, in: layout)
            occupy(0..<free.lowerBound)
            occupy(free.upperBound..<StoreLayout.zoneBlockCount)
        }
    }

    /// The map `place` that `bytes`, a block's, hold.
    ///
    /// - Throws: ``ObjectError/damaged`` when they hold another map or none, or say that a block outside
    ///   the pool is free.
    init(_ bytes: Span<UInt8>, at place: MapPlace, in layout: StoreLayout) throws(ObjectError) {
        self.init(initial: place, in: layout)

        for index in 0..<Self.bodyOffset where bytes[index] != self.bytes[index] {
            throw .damaged
        }

        for index in Self.bodyOffset..<self.bytes.count {
            // A zone's map only ever gains bits over the one nothing was stored in.
            guard bytes[index] & self.bytes[index] == self.bytes[index] else {
                throw .damaged
            }

            self.bytes[index] = bytes[index]
        }

        guard place.level > 0 else {
            return
        }

        guard bytes.extracting((Self.bodyOffset + childCount * MapEntry.byteCount)...).isZero else {
            throw .damaged
        }

        for position in 0..<childCount {
            _ = try MapEntry(in: bytes, at: Self.bodyOffset + position * MapEntry.byteCount)
        }
    }

    /// The bits of the zone `place` that are free before anything is stored; none in a zone before the
    /// pool or after it.
    private static func freeBits(of place: MapPlace, in layout: StoreLayout) -> Range<Int> {
        let zone = layout.blocks(of: place)
        let free = zone.clamped(to: layout.pool)

        guard !free.isEmpty else {
            return 0..<0
        }

        return free.lowerBound - zone.lowerBound..<free.upperBound - zone.lowerBound
    }

    /// Whether the block of bit `bit` is in use.
    func isOccupied(_ bit: Int) -> Bool {
        bytes[Self.bodyOffset + bit / UInt8.bitWidth] & 1 << (bit % UInt8.bitWidth) != 0
    }

    /// Marks the blocks of `bits` in use.
    mutating func occupy(_ bits: Range<Int>) {
        for bit in bits {
            bytes[Self.bodyOffset + bit / UInt8.bitWidth] |= 1 << (bit % UInt8.bitWidth)
        }
    }

    /// Marks every block free that objects may lie in, but for those `kept` has a bit for, the first block's
    /// the lowest of the first word.
    ///
    /// - Throws: ``ObjectError/damaged`` when one of them is free: the map then says so of a block that is
    ///   in use. It is left as it was.
    mutating func release(allBut kept: [UInt64], in layout: StoreLayout) throws(ObjectError) {
        var released = AllocationMap(initial: place, in: layout)

        for index in Self.bodyOffset..<bytes.count {
            let position = index - Self.bodyOffset
            let word = kept[position / UInt64.encodedByteCount]
            let bits = UInt8(truncatingIfNeeded: word >> (position % UInt64.encodedByteCount * UInt8.bitWidth))

            guard bytes[index] & bits == bits else {
                throw .damaged
            }

            released.bytes[index] |= bits
        }

        self = released
    }

    /// The first `count` free bits one after another; nil when the zone has none.
    func freeRun(of count: Int) -> Range<Int>? {
        var length = 0
        var bit = 0

        while bit < StoreLayout.zoneBlockCount {
            if bit % UInt8.bitWidth == 0, bytes[Self.bodyOffset + bit / UInt8.bitWidth] == Self.fullByte {
                length = 0
                bit += UInt8.bitWidth
                continue
            }

            length = isOccupied(bit) ? 0 : length + 1
            bit += 1

            if length == count {
                return bit - count..<bit
            }
        }

        return nil
    }

    /// `count` free bits in as few runs as there are, or nearly, in their order: one run when there is one so
    /// long. Nil when the zone has fewer free.
    func freeRuns(of count: Int) -> [Range<Int>]? {
        var left = self
        var runs: [Range<Int>] = []
        var missing = count
        var length = count

        // The longest first: none longer than `length` is left.
        while missing > 0, length > 0 {
            length = min(length, missing)

            if let run = left.freeRun(of: length) {
                left.occupy(run)
                runs.append(run)
                missing -= length
            } else {
                length -= 1
            }
        }

        return missing == 0 ? runs.sorted { $0.lowerBound < $1.lowerBound } : nil
    }

    /// The entry of the map `position` under this one.
    ///
    /// - Throws: ``ObjectError/damaged``, which a map that was read never does.
    func entry(_ position: Int) throws(ObjectError) -> MapEntry {
        try MapEntry(in: bytes.span, at: Self.bodyOffset + position * MapEntry.byteCount)
    }

    /// Makes `entry` the one of the map `position` under this one.
    mutating func setEntry(_ position: Int, to entry: MapEntry) {
        var span = bytes.mutableSpan
        entry.store(into: &span, at: Self.bodyOffset + position * MapEntry.byteCount)
    }
}
