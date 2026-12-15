import StoreFormat

/// Every block that objects reached from some roots lie in, found in the disk's raw bytes: the set the
/// library's walk, its marks and its trees are held against.
///
/// It shares no code with them: it takes the links where the format says they are, keeps everything it
/// found in memory, and asks nothing of what an object is. It checks no digest either.
struct ReachedBlocks {
    /// Where the number of links lies in an object, and its size before it, 32 bits each.
    private static let sizeOffset = 8

    /// Where the links' digests start.
    private static let linksOffset = 64

    /// The bytes of a digest, and of the two places of a link.
    private static let digestByteCount = 32, placesByteCount = 16

    /// The blocks.
    private(set) var blocks: Set<Int> = []

    /// The first blocks of the objects' first copies.
    private var found: Set<Int> = []

    /// What `locator`, the 64 bits of the format, names: the blocks, and whether the object has links.
    private static func place(_ locator: UInt64) -> (blocks: Range<Int>, hasLinks: Bool) {
        let first = Int(locator & 0xffff_ffff_ffff)
        return (first..<first + Int(locator >> 48 & 0xf) + 1, locator >> 52 & 1 == 1)
    }

    /// Adds all that the object whose two places are `places`, zero for none, leads to on `disk`.
    mutating func follow(_ places: (UInt64, UInt64), on disk: SimulatedBlocks) {
        var left = [places]

        while let (primary, mirror) = left.popLast() {
            let place = Self.place(primary)

            guard found.insert(place.blocks.lowerBound).inserted else {
                continue
            }

            blocks.formUnion(place.blocks)

            if mirror != 0 {
                blocks.formUnion(Self.place(mirror).blocks)
            }

            guard place.hasLinks else {
                continue
            }

            let bytes = place.blocks.reduce(into: [UInt8]()) { $0 += disk[$1] }
            let end = Int(Self.integer(bytes, Self.sizeOffset, 4))
            let count = Int(Self.integer(bytes, Self.sizeOffset + 4, 4))
            precondition(end >= Self.linksOffset + count * Self.digestByteCount, "an object's links do not fit it")

            for index in 0..<count {
                let offset = end + index * Self.placesByteCount
                left.append((Self.integer(bytes, offset, 8), Self.integer(bytes, offset + 8, 8)))
            }
        }
    }

    /// The `count` bytes at `offset` in `bytes` as an integer, the lowest first.
    private static func integer(_ bytes: [UInt8], _ offset: Int, _ count: Int) -> UInt64 {
        (0..<count).reduce(0) { $0 | UInt64(bytes[offset + $1]) << ($1 * 8) }
    }
}
