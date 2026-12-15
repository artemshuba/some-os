/// Where the pieces of an object lie that found no run of blocks long enough. It is stored twice; the
/// pieces once.
///
/// Part of the store's format on the disk, one block: never move a field.
struct FragmentDescriptor: Equatable, Sendable {
    /// The fewest pieces: an object in one lies there without a descriptor.
    static let minimumRunCount = 2

    /// How many copies of one there are, a block each.
    static let copyCount = 2

    /// What a descriptor starts with: `SWOSFRG2`, its first character in the lowest byte.
    private static let magic: UInt64 = 0x3247_5246_534f_5753

    /// Where the pair of the descriptor's own places lies.
    private static let placesOffset = 8

    /// Where the object's digest lies.
    private static let digestOffset = 24

    /// Where the number of pieces lies, 64 bits.
    private static let runCountOffset = 56

    /// Where the pieces' locators start, 64 bits each.
    private static let runsOffset = 64

    /// The bytes of one.
    private static let runByteCount = 8

    /// Where the SHA-256 of all the bytes before it lies.
    private static let checksumOffset = 4064

    /// The object whose pieces these are, at the descriptor's places.
    let object: StoredLink

    /// The pieces, in the order of the object's bytes.
    let runs: [Locator]

    /// The descriptor of `object` in `runs`; nil when they are no pieces of it: of another length
    /// together, overlapping, or too few or too many.
    init?(object: StoredLink, runs: [Locator]) {
        let blockCount = runs.reduce(0) { $0 + $1.blockCount }
        var taken = object.places.copies.map { $0.blocks }

        guard object.places.primary.isFragmented, object.places.mirror != nil, runs.count >= Self.minimumRunCount,
            blockCount == object.places.primary.blockCount
        else {
            return nil
        }

        for run in runs {
            guard !run.isFragmented, !run.hasLinks, !taken.contains(where: { $0.overlaps(run.blocks) }) else {
                return nil
            }

            taken.append(run.blocks)
        }

        self.object = object
        self.runs = runs
    }

    /// The descriptor of `object` that `bytes`, a block's, hold; nil when they hold another or none.
    init?(of object: StoredLink, in bytes: Span<UInt8>) {
        let runCount = bytes.littleEndian(at: Self.runCountOffset, as: UInt64.self)

        guard bytes.littleEndian(at: 0, as: UInt64.self) == Self.magic,
            LocationPair(in: bytes, at: Self.placesOffset) == object.places,
            Digest(in: bytes, at: Self.digestOffset) == object.digest,
            runCount <= UInt64(StoreGeometry.maximumObjectBlockCount),
            SHA256.digest(of: bytes.extracting(0..<Self.checksumOffset)) == Digest(in: bytes, at: Self.checksumOffset),
            bytes.extracting(Self.runsOffset + Int(runCount) * Self.runByteCount..<Self.checksumOffset).isZero
        else {
            return nil
        }

        var runs: [Locator] = []

        for index in 0..<Int(runCount) {
            let value = bytes.littleEndian(at: Self.runsOffset + index * Self.runByteCount, as: UInt64.self)

            guard let run = Locator(rawValue: value) else {
                return nil
            }

            runs.append(run)
        }

        self.init(object: object, runs: runs)
    }

    /// The object whose descriptor `bytes`, a block's, seem to hold; nil when they hold something else. Only
    /// ``init(of:in:)`` says whether the descriptor is whole.
    static func object(in bytes: Span<UInt8>) -> StoredLink? {
        guard bytes.littleEndian(at: 0, as: UInt64.self) == magic,
            let places = LocationPair(in: bytes, at: placesOffset), places.primary.isFragmented
        else {
            return nil
        }

        return StoredLink(digest: Digest(in: bytes, at: digestOffset), places: places)
    }

    /// Stores the descriptor in `bytes`, a block's.
    func store(into bytes: inout MutableSpan<UInt8>) {
        bytes.clear(0..<bytes.count)
        bytes.storeLittleEndian(Self.magic, at: 0)
        object.places.store(into: &bytes, at: Self.placesOffset)
        object.digest.store(into: &bytes, at: Self.digestOffset)
        bytes.storeLittleEndian(UInt64(runs.count), at: Self.runCountOffset)

        for index in runs.indices {
            bytes.storeLittleEndian(runs[index].rawValue, at: Self.runsOffset + index * Self.runByteCount)
        }

        let checksum = SHA256.digest(of: bytes.span.extracting(0..<Self.checksumOffset))
        checksum.store(into: &bytes, at: Self.checksumOffset)
    }
}
