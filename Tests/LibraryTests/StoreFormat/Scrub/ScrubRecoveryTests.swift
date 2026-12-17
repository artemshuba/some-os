import Testing

@testable import StoreFormat

/// What is left of a store when clients, the collector, the power or the disk come between a scrub's steps.
struct ScrubRecoveryTests {
    /// The power goes at any moment while a copy of everything is written again. The store opens, everything in it
    /// has a whole copy, and the next scrub finishes the work.
    @Test func aLossOfPowerDuringRepairsLosesNothing() async throws {
        let store = try await ScrubbedStore()
        let disk = store.copy()
        var engine = try await disk.openEngine()

        for (index, pair) in store.copies.enumerated() {
            disk.damage(index.isMultiple(of: 2) ? pair.primary : pair.mirror)
        }

        let damaged = disk.blocks
        #expect(try await engine.scrubAll().isStoreWhole)
        var random = SeededGenerator(seed: 1)

        for count in 0...disk.events.count {
            let loss = PowerLoss(after: disk.events.prefix(count), on: damaged)

            for fates in loss.fates(count: 4, using: &random).shuffled(using: &random).prefix(6) {
                let left = SimulatedDisk(loss.disk(after: fates))
                var engine = try await left.openEngine()
                #expect(try await engine.scrubAll().isStoreWhole, "after \(count) events")
                #expect(left.blocks == store.disk.blocks, "after \(count) events")
            }
        }
    }

    /// Sessions, commits and cycles go on between a scrub's steps, as in the interleaving tests, while copies go
    /// bad. Nothing that is reached is ever lost or free, and a cycle ends the scrub.
    @Test(arguments: 0..<16 as Range<UInt64>)
    func aScrubBesideClientsFindsTheStoreWhole(seed: UInt64) async throws {
        let isSmall = seed.isMultiple(of: 2)
        let limits = isSmall ? StoreEngine<SimulatedMedium>.smallLimits : ReclaimLimits()
        var trace = try await ReclaimTrace(blockCount: isSmall ? 70_000 : 768, seed: seed + 500, limits: limits)
        var random = SeededGenerator(seed: seed)
        var finishedCount = 0
        var endedCount = 0
        var repairedCount = 0
        var damaged: Set<Int> = []

        for _ in 0..<400 {
            try await trace.goOn()
            let wasReclaiming = trace.engine.isReclaiming

            guard trace.engine.isScrubbing || trace.engine.startScrubbing(limits) else {
                #expect(wasReclaiming)
                endedCount += trace.engine.scrubReport.isComplete ? 0 : 1
                trace.engine.stopReclaiming()
                continue
            }

            // The second copy: the check after each thing that happens reads the first alone.
            if Int.random(in: 0..<8, using: &random) == 0 {
                let roots = trace.engine.publications.compactMap { $0.state.heads.places.mirror?.block }
                let block = roots[Int.random(in: 0..<roots.count, using: &random)]

                if damaged.insert(block).inserted {
                    trace.disk.damage(block)
                }
            }

            for _ in 0..<Int.random(in: 1...30, using: &random) where trace.engine.isScrubbing {
                if try await !trace.engine.goOnScrubbing() {
                    let report = trace.engine.scrubReport
                    #expect(report.isStoreWhole, "\(report)")
                    finishedCount += 1
                    damaged = []
                    repairedCount += report.repairedCopyCount
                }
            }
        }

        trace.engine.stopScrubbing()
        #expect(try await trace.engine.scrubAll(limits).isStoreWhole)
        try await trace.finish(holdsOn: seed.isMultiple(of: 3))
        #expect(finishedCount > 5 && endedCount > 5 && repairedCount > 0, "\(finishedCount), \(endedCount)")
    }

    /// An idle collector owns neither the marks nor the pins of an inspection in progress.
    @Test func stoppingAnIdleCollectorLeavesTheScrubAlone() async throws {
        let store = try await ScrubbedStore()
        var engine = try await store.disk.openEngine()
        try #require(engine.startScrubbing() == true)

        while engine.scrub?.walk == nil {
            try #require(try await engine.goOnScrubbing() == true)
        }

        engine.stopReclaiming()

        while try await engine.goOnScrubbing() {}

        #expect(engine.scrubReport.isComplete && engine.scrubReport.isStoreWhole)
        #expect(engine.scrubReport.blockCount == store.copies.count * 2 + store.singleBlocks.count)
    }

    /// A session ends while a scrub walks, and the scrub is stopped. What only that session had goes with the
    /// next cycle.
    @Test func aStoppedScrubKeepsNothing() async throws {
        let store = try await ScrubbedStore()
        var engine = try await store.disk.openEngine()
        let holder = engine.makePinHolder()
        engine.pin(try await engine.put(SampleDocument(title: "in no revision")), for: holder)
        #expect(engine.startScrubbing() == true)

        while engine.scrub?.walk == nil {
            _ = try await engine.goOnScrubbing()
        }

        engine.release(holder)
        engine.stopScrubbing()
        #expect(engine.isScrubbing == false && engine.space.marks == nil)
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: store.disk, "after a scrub that was stopped")
    }

    /// A cycle that begins ends the scrub, whose report says that it is not complete; none begins beside a cycle.
    @Test func aCycleComesBeforeAScrub() async throws {
        let store = try await ScrubbedStore()
        var engine = try await store.disk.openEngine()
        #expect(engine.startScrubbing() == true)

        while engine.scrub?.walk == nil {
            _ = try await engine.goOnScrubbing()
        }

        engine.startReclaiming()
        #expect(engine.isScrubbing == false && engine.scrubReport.isComplete == false)
        #expect(engine.scrubReport.objectCount > 0)
        #expect(try await engine.goOnScrubbing() == false)
        #expect(engine.startScrubbing() == false)
        _ = try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: store.disk, "after a scrub that was ended")
        #expect(try await engine.scrubAll().isStoreWhole)
    }

    /// A block that the maps said is free, though a node's second copy lies there, was given to a client while the
    /// scrub went on. What the client stored is not written over.
    @Test func aBlockThatSomebodyElseHasIsNotWrittenOver() async throws {
        let store = try await ScrubbedStore()
        let disk = store.copy()
        var engine = try await disk.openEngine()
        let mirror = try #require(engine.current.state.heads.places.mirror).block
        try await engine.free(mirror)
        #expect(engine.startScrubbing() == true)

        while engine.scrub?.walk == nil {
            _ = try await engine.goOnScrubbing()
        }

        var stored: [StoredLink] = []

        while try await !engine.space.blocks.isTaken(mirror, on: engine.space.medium) {
            stored.append(try await engine.put(SampleDocument(title: "\(stored.count)")))
        }

        let last = try #require(stored.last)
        #expect(last.places.primary.block == mirror)

        while try await engine.goOnScrubbing() {}

        #expect(engine.scrubReport.badCopyCount == 1 && engine.scrubReport.repairedCopyCount == 0)
        #expect(engine.scrubReport.firstBadBlock == mirror && !engine.scrubReport.isStoreWhole)
        #expect(try await engine.document(of: last).title == "\(stored.count - 1)")
    }

    /// The disk refuses to write or to read some blocks: what lies there counts as bad, and the scrub goes on.
    @Test func aPlaceTheDiskRefusesIsCountedAndPassedOver() async throws {
        let store = try await ScrubbedStore()
        let heads = try #require(store.copies.first { $0.primary >= 64 })

        for manner in [
            SimulatedDisk.Manner.refusesToWrite(heads.primary..<heads.primary + 1),
            .refusesToRead(heads.primary..<heads.primary + 1),
        ] {
            let disk = store.copy()
            var engine = try await disk.openEngine()
            disk.damage(heads.primary)
            disk.setManner(manner)
            let report = try await engine.scrubAll()
            #expect(report.isComplete && report.badCopyCount == 1 && report.repairedCopyCount == 0)
            #expect(report.firstBadBlock == heads.primary && report.lostCount == 0)
        }

        let disk = store.copy()
        var engine = try await disk.openEngine()
        let value = store.singleBlocks[0]
        disk.setManner(.refusesToRead(value..<value + 1))
        let report = try await engine.scrubAll()
        #expect(report.isComplete && report.lostCount == 1 && report.firstLostBlock == value)
    }

    /// The disk fails for two requests, at any moment of a scrub, while the second copy of a zone's map is bad. With
    /// two zones that map hangs from another, which has to be read again to find it. A scrub that did not come to the
    /// bad copy does not call the store whole.
    @Test func aScrubThatPassedOverAMapDoesNotCallTheStoreWhole() async throws {
        let count = 2 * StoreLayout.zoneBlockCount
        let layout = try #require(StoreLayout(blockCount: count))
        let whole = SimulatedDisk.marked(blockCount: count)
        _ = try await whole.openEngine().publicationCount
        let slots = (0..<StoreLayout.slotCount).map { layout.mapBlocks(MapPlace(level: 0, index: 0), slot: $0) }
        let mirror = try #require(slots.first { whole.blocks[$0.mirror] != SimulatedBlocks.blank }?.mirror)

        let sound = SimulatedDisk(whole.blocks)
        var engine = try await sound.openEngine()
        let first = sound.requestCount
        let report = try await engine.scrubAll()
        #expect(report.isStoreWhole)

        for start in first..<sound.requestCount {
            let disk = SimulatedDisk(whole.blocks)
            var engine = try await disk.openEngine()
            disk.damage(mirror)
            disk.setManner(.refusesDuring(start..<start + 2))
            let isWhole = try? await engine.scrubAll().isStoreWhole
            #expect(isWhole != true || disk.blocks[mirror] == whole.blocks[mirror], "requests from \(start)")

            disk.setManner(.faithful)
            #expect(try await engine.scrubAll().isStoreWhole, "again after requests from \(start)")
            #expect(disk.blocks.difference(from: whole.blocks) == nil, "again after requests from \(start)")
        }
    }

    /// A map on the disk says that a value's block is free, and the disk fails for two requests while the maps are
    /// held against what the scrub found. A scrub that compared nothing does not call the store whole.
    @Test func aScrubThatPassedOverAComparisonDoesNotCallTheStoreWhole() async throws {
        let store = try await ScrubbedStore()
        let wrong = store.copy()
        var writer = try await wrong.openEngine()
        try await writer.free(try #require(store.singleBlocks.last))
        let link = try await writer.put(SampleDocument(title: "later"))
        _ = try await writer.commit([.put(EntryRow(name: "later", value: link))], onto: nil, of: "other")

        let sound = SimulatedDisk(wrong.blocks)
        var engine = try await sound.openEngine()
        #expect(engine.startScrubbing() == true)

        while engine.scrub?.comparedZone == nil {
            try #require(try await engine.goOnScrubbing() == true)
        }

        let first = sound.requestCount

        while try await engine.goOnScrubbing() {}

        #expect(engine.scrubReport.freeInUseCount == 1 && engine.scrubReport.lostCount == 0)
        #expect(sound.requestCount > first)

        for start in first..<sound.requestCount {
            let disk = SimulatedDisk(wrong.blocks)
            var engine = try await disk.openEngine()
            disk.setManner(.refusesDuring(start..<start + 2))
            let isWhole = try? await engine.scrubAll().isStoreWhole
            #expect(isWhole != true, "requests from \(start)")
        }
    }

    /// A disk that answers nothing any more is no damage: the scrub ends, and counts nothing as lost.
    @Test func aDiskThatIsGoneEndsTheScrub() async throws {
        let store = try await ScrubbedStore()

        for stepCount in 0..<60 {
            let disk = store.copy()
            var engine = try await disk.openEngine()
            #expect(engine.startScrubbing() == true)

            for _ in 0..<stepCount {
                _ = try await engine.goOnScrubbing()
            }

            disk.setManner(.refusesToRead(0..<disk.blockCount))

            do throws(StoreFailure) {
                while try await engine.goOnScrubbing() {}
                Issue.record("a scrub came to its end without a disk")
            } catch {
                #expect(error == .medium)
            }

            #expect(engine.isScrubbing == false && engine.scrubReport.isComplete == false)
            #expect(engine.scrubReport.lostCount == 0 && engine.scrubReport.badCopyCount == 0)
        }
    }
}
