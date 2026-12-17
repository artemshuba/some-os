import Testing

@testable import StoreFormat

/// What a scrub reads, finds and writes again.
struct ScrubTests {
    /// A scrub reads every block that is reached once, and writes nothing.
    @Test func aWholeStoreIsReadWhole() async throws {
        let store = try await ScrubbedStore()
        var engine = try await store.disk.openEngine()
        let report = try await engine.scrubAll()
        #expect(report.isStoreWhole)
        #expect(report.blockCount == store.copies.count * 2 + store.singleBlocks.count)
        #expect(report.firstBadBlock == nil && report.firstLostBlock == nil)
        #expect(store.disk.writeCount == 0)
    }

    /// Either copy of everything stored twice, one at a time: the scrub finds it and writes it again.
    @Test func everyBadCopyIsFoundAndWrittenAgain() async throws {
        let store = try await ScrubbedStore()
        #expect(store.copies.count > 14)

        for pair in store.copies {
            for block in [pair.primary, pair.mirror] {
                let disk = store.copy()
                var engine = try await disk.openEngine()
                disk.damage(block)
                let report = try await engine.scrubAll()
                #expect(report.badCopyCount == 1 && report.repairedCopyCount == 1, "block \(block)")
                #expect(report.firstBadBlock == block && report.isStoreWhole, "block \(block)")
                #expect(disk.blocks.difference(from: store.disk.blocks) == nil, "block \(block)")
            }
        }
    }

    /// One copy of everything at once, with the least memory a walk can have.
    @Test(arguments: [ReclaimLimits(), StoreEngine<SimulatedMedium>.smallLimits])
    func aBadCopyOfEverythingAtOnceIsWrittenAgain(limits: ReclaimLimits) async throws {
        let store = try await ScrubbedStore()
        let disk = store.copy()
        var engine = try await disk.openEngine()

        for (index, pair) in store.copies.enumerated() {
            disk.damage(index.isMultiple(of: 2) ? pair.primary : pair.mirror)
        }

        let report = try await engine.scrubAll(limits)
        #expect(report.badCopyCount == store.copies.count && report.isStoreWhole)
        #expect(disk.blocks.difference(from: store.disk.blocks) == nil)
        #expect(try await engine.scrubAll().badCopyCount == 0)
    }

    /// What has no whole copy is counted once, nothing is written for it, and the rest is still read.
    @Test func whatIsLostIsCountedAndLeftAsItIs() async throws {
        let store = try await ScrubbedStore()
        let values = stride(from: 0, to: store.singleBlocks.count, by: 5).map { store.singleBlocks[$0] }
        let lost = store.copies.map { ([$0.primary, $0.mirror], $0.primary) } + values.map { ([$0], nil) }
        var partCount = 0

        for (blocks, first) in lost {
            let disk = store.copy()
            var engine = try await disk.openEngine()

            for block in blocks {
                disk.damage(block)
            }

            let damaged = disk.blocks
            let report = try await engine.scrubAll()
            #expect(report.isComplete && !report.isStoreWhole, "blocks \(blocks)")
            #expect(report.lostCount == 1 && report.badCopyCount == 0, "blocks \(blocks)")
            #expect(first == nil || report.firstLostBlock == first, "blocks \(blocks)")
            #expect(report.freeInUseCount == 0, "blocks \(blocks)")
            #expect(disk.blocks == damaged && disk.writeCount == 0, "blocks \(blocks)")
            partCount += report.objectCount > store.copies.count / 2 ? 1 : 0
        }

        #expect(partCount > lost.count / 2, "a loss ends a scrub")
    }

    /// Of a disk of 1 TiB every level's maps are read, and the zones nothing was stored in are passed over.
    @Test func theMapsOfALargeStoreAreReadLevelByLevel() async throws {
        let disk = SimulatedDisk.marked(blockCount: 1 << 28)
        var engine = try await disk.openEngine()

        for number in 1...3 {
            _ = try await engine.commit(SampleDocument(title: "\(number)"), as: "entry", of: ScrubbedStore.notes)
        }

        let store = try await ScrubbedStore(of: disk)
        let layout = engine.space.layout
        #expect(layout.levelCounts.count == 3)
        #expect(try await engine.scrubAll().blockCount == store.copies.count * 2 + store.singleBlocks.count)

        for pair in store.copies where pair.primary < layout.scratch.lowerBound {
            disk.damage(pair.mirror)
        }

        let maps = store.copies.filter { $0.primary < layout.scratch.lowerBound }
        #expect(maps.count > 8)
        let report = try await engine.scrubAll()
        #expect(report.badCopyCount == maps.count && report.isStoreWhole)

        // Nothing under a lost map is read, and nothing of it is counted as lost besides.
        let top = layout.mapBlocks(layout.topMap, slot: try #require(engine.current.map.slot))
        disk.damage(top.primary)
        disk.damage(top.mirror)
        #expect(try await engine.scrubAll().lostCount == 1)
    }

    /// A chain of values longer than the queue: each is read and counted once, a broken one ends only what lies
    /// behind it.
    @Test func aLongChainIsReadOnceHoweverLittleMemoryThereIs() async throws {
        let disk = SimulatedDisk.marked(blockCount: 1024)
        var engine = try await disk.openEngine()
        var links = [try await engine.put(SampleDocument(title: "0"))]

        for number in 1..<150 {
            var document = SampleDocument(title: "\(number)")
            document.origin = ObjectID(links[number - 1].digest)
            links.append(try await engine.put(document, knowing: [links[number - 1]]))
        }

        _ = try await engine.commit([.put(EntryRow(name: "last", value: links[149]))], onto: nil, of: "chain")
        let whole = try await engine.scrubAll()
        let small = try await engine.scrubAll(StoreEngine<SimulatedMedium>.smallLimits)
        #expect(whole == small && whole.isStoreWhole)

        disk.damage(links[100].places.primary.block)
        let broken = try await engine.scrubAll(StoreEngine<SimulatedMedium>.smallLimits)
        #expect(broken.lostCount == 1 && broken.firstLostBlock == links[100].places.primary.block)
        #expect(broken.objectCount == whole.objectCount - 100)
    }

    /// An older revision that went from the history is read as long as a session has it open.
    @Test func whatOnlyASessionKeepsIsReadToo() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let first = try await engine.commit(SampleDocument(title: "1"), as: "entry", of: ScrubbedStore.notes)
        let value = try #require(try await engine.value(of: "entry", in: first.entries))

        for number in 2...4 {
            _ = try await engine.commit(SampleDocument(title: "\(number)"), as: "entry", of: ScrubbedStore.notes)
        }

        let holder = engine.makePinHolder()
        engine.pin(try #require(first.entries), for: holder)
        try await engine.removeRevisions([1], of: ScrubbedStore.notes)
        try await engine.checkpoint()
        disk.damage(value.places.primary.block)
        #expect(try await engine.scrubAll().firstLostBlock == value.places.primary.block)

        engine.release(holder)
        #expect(try await engine.scrubAll().isStoreWhole)
    }

    /// A block that is in use and that its map says is free is counted, and the map is left as it is.
    @Test func aFreeBlockInUseIsCounted() async throws {
        let store = try await ScrubbedStore()
        let disk = store.copy()
        var engine = try await disk.openEngine()
        let block = try #require(store.singleBlocks.first)
        try await engine.free(block)
        try await engine.checkpoint()
        let blocks = disk.blocks
        let report = try await engine.scrubAll()
        #expect(report.freeInUseCount == 1 && report.lostCount == 0 && !report.isStoreWhole)
        #expect(disk.blocks == blocks)
    }
}

extension StoreEngine where Medium == SimulatedMedium {
    /// Has the map say that `block`, which is in use, is free.
    mutating func free(_ block: Int) async throws {
        var marks = MarkPage(zone: block / StoreLayout.zoneBlockCount)
        let first = marks.zone * StoreLayout.zoneBlockCount

        for other in space.layout.pool where other / StoreLayout.zoneBlockCount == marks.zone && other != block {
            if try await space.blocks.isTaken(other, on: space.medium) {
                marks[other - first] = .protected
            }
        }

        #expect(try await space.blocks.free(allBut: marks, on: space.medium) == 1)
    }
}
