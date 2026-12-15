/// Where everything lies in a store of some number of blocks.
///
/// The publications and the allocation maps have places of their own at both ends of the extent, each
/// three times over in two copies. After the first ones come the collector's two bitmaps, and between
/// them and the last ones the pool, where all objects lie.
///
/// Part of the store's format on the disk: never change a number or a rule of it.
struct StoreLayout: Equatable, Sendable {
    /// The blocks one zone's map has a bit for: 126 MiB of them.
    static let zoneBlockCount = 32_256

    /// The maps that one map above has an entry for.
    static let mapFanout = 100

    /// The versions of a publication or a map that have a place: the current one, the one before it and
    /// the next.
    static var slotCount: Int { StoreGeometry.publicationSlotCount }

    /// The collector's bitmaps: it keeps two bits for each block.
    static let scratchPlaneCount = 2

    /// The fewest blocks a store has, 1 MiB: enough for its fixed places and its reserves.
    static let minimumBlockCount = 256

    /// The most blocks a store has, 2^48: what a ``Locator`` can name.
    static var maximumBlockCount: Int { StoreGeometry.maximumBlockCount }

    /// The blocks kept for removing one name from a full store: both copies of every node on two paths of
    /// the greatest length, of a neighbor for each node of one, and of the root.
    static let emergencyReserve = 98

    /// The working reserve is one block in this many, for removals and for what makes room.
    private static let workingShare = 64

    /// How many blocks the store has.
    let blockCount: Int

    /// How many maps each level has, the zones' first. The last has one.
    let levelCounts: [Int]

    /// How many zones the store has, the last perhaps a part of one.
    var zoneCount: Int { levelCounts[0] }

    /// The one map above all others.
    var topMap: MapPlace { MapPlace(level: levelCounts.count - 1, index: 0) }

    /// The blocks of the collector's bitmaps, which hold nothing between its passes.
    var scratch: Range<Int> { fixedBlockCount..<fixedBlockCount + Self.scratchPlaneCount * zoneCount }

    /// The blocks objects lie in: all the others.
    var pool: Range<Int> { scratch.upperBound..<blockCount - fixedBlockCount }

    /// The blocks kept for removals and for making room, beside ``emergencyReserve``.
    var workingReserve: Int {
        max(Self.emergencyReserve, (blockCount + Self.workingShare - 1) / Self.workingShare)
    }

    /// The blocks at each end of the store that its publications and maps take.
    private var fixedBlockCount: Int { Self.slotCount * (1 + levelCounts.reduce(0, +)) }

    /// The layout of a store of `blockCount` blocks; nil when no store has so many or so few.
    init?(blockCount: Int) {
        guard blockCount >= Self.minimumBlockCount, blockCount <= Self.maximumBlockCount else {
            return nil
        }

        var counts = [Self.quotient(blockCount, Self.zoneBlockCount)]

        while let last = counts.last, last > 1 {
            counts.append(Self.quotient(last, Self.mapFanout))
        }

        self.blockCount = blockCount
        levelCounts = counts
    }

    /// `dividend` divided by `divisor`, rounded up.
    private static func quotient(_ dividend: Int, _ divisor: Int) -> Int {
        (dividend + divisor - 1) / divisor
    }

    /// The two blocks of slot `slot` of the publications.
    func publicationBlocks(slot: Int) -> BlockPair {
        BlockPair(primary: slot, mirror: blockCount - 1 - slot)
    }

    /// The two blocks of slot `slot` of the map `place`.
    func mapBlocks(_ place: MapPlace, slot: Int) -> BlockPair {
        let block = Self.slotCount * (1 + mapNumber(place)) + slot
        return BlockPair(primary: block, mirror: blockCount - 1 - block)
    }

    /// The block of the collector's bitmap `plane` that has the bits of the zone `zone`.
    func scratchBlock(plane: Int, zone: Int) -> Int {
        scratch.lowerBound + plane * zoneCount + zone
    }

    /// Which of all maps `place` is, counted from the first zone's up through the levels.
    func mapNumber(_ place: MapPlace) -> Int {
        levelCounts[..<place.level].reduce(place.index, +)
    }

    /// The blocks the map `place` and those under it have bits for.
    func blocks(of place: MapPlace) -> Range<Int> {
        let span = Self.zoneBlockCount * zones(underMapOfLevel: place.level)
        return place.index * span..<min(blockCount, (place.index + 1) * span)
    }

    /// How many zones lie under a map of level `level`.
    func zones(underMapOfLevel level: Int) -> Int {
        (0..<level).reduce(1) { count, _ in count * Self.mapFanout }
    }

    /// What the map `place` has one of for each: blocks of its zone, or maps under it.
    func childCount(of place: MapPlace) -> Int {
        guard place.level > 0 else {
            return blocks(of: place).count
        }

        return min(Self.mapFanout, levelCounts[place.level - 1] - place.index * Self.mapFanout)
    }

    /// How many blocks under the map `place` were free before anything was stored.
    func initialFreeBlockCount(of place: MapPlace) -> Int {
        blocks(of: place).clamped(to: pool).count
    }

    /// Whether both copies `places` names lie in the pool.
    func holds(_ places: LocationPair) -> Bool {
        pool.contains(places.primary.blocks) && (places.mirror.map { pool.contains($0.blocks) } ?? true)
    }
}
