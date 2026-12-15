import Testing

@testable import StoreFormat

struct StoreLayoutTests {
    /// The numbers of the demonstration's store, which are never to change.
    @Test func theLayoutOfThreeMebibytesIsTheFormats() throws {
        let layout = try #require(StoreLayout(blockCount: 768))
        #expect(layout.levelCounts == [1])
        #expect(layout.publicationBlocks(slot: 2) == BlockPair(primary: 2, mirror: 765))
        #expect(layout.mapBlocks(layout.topMap, slot: 0) == BlockPair(primary: 3, mirror: 764))
        #expect(layout.mapBlocks(layout.topMap, slot: 2) == BlockPair(primary: 5, mirror: 762))
        #expect(layout.scratch == 6..<8)
        #expect(layout.pool == 8..<762)
        #expect(layout.workingReserve == 98)
    }

    /// Sizes around the ends of a zone, of a level, and of what the format can name.
    @Test(arguments: [
        (256, [1], 242), (32_256, [1], 32_242), (32_257, [2, 1], 32_229), (3_225_600, [100, 1], 3_224_788),
        (3_225_601, [101, 2, 1], 3_224_769), (1 << 24, [521, 6, 1], 16_773_000),
        (1 << 28, [8323, 84, 1], 268_368_356),
        (1 << 48, [8_726_282_761, 87_262_828, 872_629, 8727, 88, 1], 281_404_637_582_924),
    ])
    func eachSizeHasItsLevelsAndItsPool(blockCount: Int, levelCounts: [Int], poolCount: Int) throws {
        let layout = try #require(StoreLayout(blockCount: blockCount))
        #expect(layout.levelCounts == levelCounts)
        #expect(layout.pool.count == poolCount)
        #expect(layout.initialFreeBlockCount(of: layout.topMap) == poolCount)
        #expect(layout.blocks(of: layout.topMap) == 0..<blockCount)

        // The last map's last slot ends where the bitmaps start, and its mirror where the pool ends.
        let last = layout.mapBlocks(layout.topMap, slot: StoreLayout.slotCount - 1)
        #expect(last.primary + 1 == layout.scratch.lowerBound)
        #expect(last.mirror == layout.pool.upperBound)
    }

    @Test(arguments: [0, 255, (1 << 48) + 1])
    func noOtherSizeHasALayout(blockCount: Int) {
        #expect(StoreLayout(blockCount: blockCount) == nil)
    }

    /// Every fixed place, its mirror, the bitmaps and the pool: each block has exactly one use.
    @Test(arguments: [256, 768, 101 * 32_256 + 1])
    func noTwoThingsShareABlock(blockCount: Int) throws {
        let layout = try #require(StoreLayout(blockCount: blockCount))
        var used = Set(layout.scratch)

        for slot in 0..<StoreLayout.slotCount {
            var places = [layout.publicationBlocks(slot: slot)]

            for (level, count) in layout.levelCounts.enumerated() {
                places += (0..<count).map { layout.mapBlocks(MapPlace(level: level, index: $0), slot: slot) }
            }

            for place in places {
                #expect(used.insert(place.primary).inserted && used.insert(place.mirror).inserted)
            }
        }

        #expect(used.count + layout.pool.count == blockCount)
        #expect(used.allSatisfy { !layout.pool.contains($0) })
    }

    @Test func aMapsChildrenCoverWhatItDoes() throws {
        let layout = try #require(StoreLayout(blockCount: 101 * 32_256 + 1))

        for place in [layout.topMap, MapPlace(level: 1, index: 0), MapPlace(level: 1, index: 1)] {
            let children = (0..<layout.childCount(of: place)).map { place.child($0) }
            #expect(children.allSatisfy { $0.parent == place })
            #expect(children.first.map { layout.blocks(of: $0).lowerBound } == layout.blocks(of: place).lowerBound)
            #expect(children.last.map { layout.blocks(of: $0).upperBound } == layout.blocks(of: place).upperBound)
            #expect(
                children.reduce(0) { $0 + layout.initialFreeBlockCount(of: $1) }
                    == layout.initialFreeBlockCount(of: place))
        }

        #expect(layout.childCount(of: MapPlace(level: 0, index: 101)) == 1, "the last zone has one block")
    }
}
