import Testing

@testable import StoreFormat

/// What a walk knows of each block, in memory and on the disk.
struct BlockMarksTests {
    /// A store of three zones and a part of one.
    private static let blockCount = 100_000

    /// Every mark.
    private static let all: [BlockMark] = [.unseen, .pending, .protected, .tentative]

    @Test func aSummaryNamesTheZonesThatWereAdded() {
        for (zoneCount, groupSize) in [(1, 1), (63, 1), (200, 1), (32_768, 1), (32_769, 2), (100_000, 4)] {
            var random = SeededGenerator(seed: UInt64(zoneCount))
            var summary = ZoneSummary(zoneCount: zoneCount)
            var added: Set<Int> = []
            #expect(summary.first(from: 0) == nil)

            for _ in 0..<20 {
                let zone = Int.random(in: 0..<zoneCount, using: &random)
                summary.insert(zone)
                added.formUnion(summary.group(of: zone))
                #expect(summary.group(of: zone).contains(zone) && summary.group(of: zone).count <= groupSize)
            }

            for _ in 0..<200 {
                let zone = Int.random(in: 0...zoneCount, using: &random)
                #expect(summary.first(from: zone) == added.filter { $0 >= zone }.min())
            }

            summary.removeAll()
            #expect(summary.first(from: 0) == nil)
        }
    }

    /// Any number of pages in memory, the fewest too, gives the marks that were set.
    @Test(arguments: [1, 2, 4])
    func marksAreWhatTheyWereSetTo(pageLimit: Int) async throws {
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        let medium = SimulatedMedium(disk: disk)

        // What another walk, with the same number, left there.
        for block in layout.scratch {
            try disk.write([UInt8](repeating: 0xa5, count: StoreGeometry.blockByteCount), at: block)
        }

        var marks = BlockMarks(layout: layout, pass: 1, pageLimit: pageLimit)
        var expected: [Int: BlockMark] = [:]
        var random = SeededGenerator(seed: UInt64(pageLimit))

        for step in 0..<2_000 {
            let first = Int.random(in: 0..<Self.blockCount - 16, using: &random)
            let blocks = first..<first + Int.random(in: 1...16, using: &random)
            let mark = Self.all[Int.random(in: 0..<4, using: &random)]
            try await marks.set(mark, for: blocks, on: medium)

            for block in blocks {
                expected[block] = mark
            }

            if step % 500 == 499 {
                let zone = Int.random(in: 0..<layout.zoneCount, using: &random)
                let isInZone = { (block: Int) in block / StoreLayout.zoneBlockCount == zone }
                let pending = expected.filter { $0.value == .pending && isInZone($0.key) }.keys.min()
                let start = zone * StoreLayout.zoneBlockCount
                #expect(try await marks.firstPending(from: start, on: medium) == pending)
                try await marks.settleTentative(inZone: zone, isAccepted: false, on: medium)

                for (block, mark) in expected where isInZone(block) && mark != .protected {
                    expected[block] = .unseen
                }
            }
        }

        for (block, mark) in expected {
            #expect(try await marks.mark(of: block, on: medium) == mark)
        }

        let isPaged = pageLimit < layout.zoneCount
        #expect((disk.requestCount > layout.scratch.count) == isPaged)
    }

    @Test func tentativeMarksAreKeptOrTakenBackAndProtectedOnesStay() {
        var page = MarkPage(zone: 0)
        page[3] = .protected
        page[64] = .tentative
        page[70] = .pending
        #expect(!page.isSettled)
        #expect(page.firstPending(from: 0) == 70 && page.firstPending(from: 70) == 70)
        #expect(page.firstPending(from: 71) == nil)

        var rejected = page
        rejected.rejectTentative()
        #expect(rejected.isSettled)
        #expect(rejected[3] == .protected && rejected[64] == .unseen && rejected[70] == .unseen)

        page[70] = .tentative
        page.acceptTentative()
        #expect(page.isSettled)
        #expect([3, 64, 70].allSatisfy { page[$0] == .protected } && page[4] == .unseen)
    }

    @Test func aPageThatIsNotWhatWasWrittenIsDamage() async throws {
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        let medium = SimulatedMedium(disk: disk)
        var marks = BlockMarks(layout: layout, pass: 5, pageLimit: 1)
        try await marks.set(.protected, for: 100..<101, on: medium)
        try await marks.set(.protected, for: 40_000..<40_001, on: medium)

        for plane in 0..<StoreLayout.scratchPlaneCount {
            let block = layout.scratchBlock(plane: plane, zone: 0)
            let whole = try disk.read(block, count: 1)

            // The magic, the zone, the walk, the bitmap, the checksum, a bit.
            for offset in [0, 8, 16, 24, 32, 64, 4095] {
                var bytes = whole
                bytes[offset] ^= 1
                try disk.write(bytes, at: block)
                var read = marks
                await #expect(throws: StoreFailure.damaged(block: block)) {
                    try await read.mark(of: 100, on: medium)
                }
            }

            try disk.write(whole, at: block)
        }

        #expect(try await marks.mark(of: 100, on: medium) == .protected)
    }

    /// Where one bit stands for several zones, none of them is taken for written before it was.
    @Test func zonesThatShareABitAreWrittenTogether() async throws {
        let blockCount = StoreLayout.zoneBlockCount * 70_000
        let layout = try #require(StoreLayout(blockCount: blockCount))
        let disk = SimulatedDisk(blockCount: blockCount)
        let medium = SimulatedMedium(disk: disk)
        var marks = BlockMarks(layout: layout, pass: 1, pageLimit: 1)

        for zone in [3, 4, 5, 69_999] {
            try await marks.set(
                .protected, for: zone * StoreLayout.zoneBlockCount..<zone * StoreLayout.zoneBlockCount + 1, on: medium)
        }

        for zone in 0..<9 {
            let mark = try await marks.mark(of: zone * StoreLayout.zoneBlockCount, on: medium)
            #expect(mark == ((3...5).contains(zone) ? .protected : .unseen), "zone \(zone)")
        }
    }
}
