import Testing

@testable import StoreFormat

/// Objects that find no run of free blocks long enough, and lie in pieces.
struct ObjectPiecesTests {
    /// A collection beside the notes between the holes.
    private static var papers: StoreName { "papers" }

    /// The blocks of the demonstration's store.
    private static let blockCount = 768

    /// The blocks that ordinary clients leave in it.
    private static let reserves = 196

    /// The blocks of the largest object, and of both lists of its pieces.
    private static let largestBlockCount = 16, listBlockCount = 2

    /// A document of `blockCount` blocks.
    private static func document(_ title: String, blockCount: Int) -> SampleDocument {
        let byteCount = (blockCount - 1) * StoreGeometry.blockByteCount + 1_000
        return SampleDocument(title: title, body: (0..<byteCount).map { UInt8(truncatingIfNeeded: $0 * 31 >> 4) })
    }

    /// Takes free blocks of `engine` for nothing until `count` are left.
    private static func leave(_ count: Int, in engine: inout StoreEngine<SimulatedMedium>) async throws {
        while engine.freeBlockCount > count {
            _ = try await engine.space.blocks.takeBlock(for: .primary, on: engine.space.medium)
        }
    }

    /// The list of the pieces of `link`'s object, as its first copy on `disk` has it.
    private static func descriptor(of link: StoredLink, on disk: SimulatedDisk) throws -> FragmentDescriptor {
        let bytes = try disk.read(link.places.primary.block, count: 1)
        let descriptor = FragmentDescriptor(of: link, in: bytes.span)
        return try #require(descriptor)
    }

    /// The largest object there is takes sixteen holes and two for the list of them. It is read, stays when room
    /// is made and when the store is opened again, and leaves every block of its own once it goes.
    @Test func theLargestObjectLiesInSixteenHoles() async throws {
        let disk = try await HoledStore.disk(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        let free = engine.freeBlockCount
        let document = Self.document("large", blockCount: Self.largestBlockCount)
        let link = try await engine.put(document)
        #expect(link.places.primary.isFragmented && !link.places.primary.hasLinks)
        #expect(link.blockCount == Self.largestBlockCount)
        #expect(try Self.descriptor(of: link, on: disk).runs.count == Self.largestBlockCount)
        #expect(free - engine.freeBlockCount == Self.largestBlockCount + Self.listBlockCount)
        #expect(try await engine.document(of: link) == document)

        // One that leads to it is in pieces, too, and is read to come to it.
        var follower = Self.document("follower", blockCount: 3)
        follower.origin = ObjectID(link.digest)
        let followerLink = try await engine.put(follower, knowing: [link])
        #expect(followerLink.places.primary.isFragmented && followerLink.places.primary.hasLinks)
        let rows = [EntryRow(name: "a follower", value: followerLink), EntryRow(name: "large", value: link)]
        let entries = try await engine.commit(
            rows.map { .put($0) }, onto: nil, of: Self.papers, keepsHistory: false
        ).entries
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "with objects in pieces")

        var reopened = try await disk.openEngine()
        let found = try await reopened.documents(in: try await reopened.head(of: Self.papers)?.entries)
        #expect(found == ["a follower": follower, "large": document])
        try await reopened.checkEverythingReachedIsWhole()

        // Two commits, as the publication before keeps what the first of them removes.
        let kept = try await reopened.commit(
            [.remove("a follower"), .remove("large")], onto: entries, of: Self.papers, keepsHistory: false)
        _ = try await reopened.commit([], onto: kept.entries, of: Self.papers, keepsHistory: false)
        try await reopened.reclaimAll()
        try await reopened.checkNothingElseIsTaken(on: disk, "once they are gone")
    }

    /// The holes are longer than a block: the pieces are as long as they can be.
    @Test func thePiecesAreAsLongAsTheHoles() async throws {
        let disk = try await HoledStore.disk(blockCount: Self.blockCount, holeBlockCount: 5)
        var engine = try await disk.openEngine()
        let document = Self.document("large", blockCount: Self.largestBlockCount)
        let link = try await engine.put(document)
        let runs = try Self.descriptor(of: link, on: disk).runs
        #expect(runs.map { $0.blockCount }.sorted() == [1, 5, 5, 5])
        #expect(try await engine.document(of: link) == document)

        // What fits a hole lies there in one.
        let short = try await engine.put(Self.document("short", blockCount: 5))
        #expect(!short.places.primary.isFragmented && short.places.mirror == nil)
    }

    /// Without room for the list, too, beside what is kept for removals, nothing is taken or written.
    @Test func theListOfPiecesNeedsRoomToo() async throws {
        let disk = try await HoledStore.disk(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        let document = Self.document("large", blockCount: Self.largestBlockCount)
        let needed = Self.largestBlockCount + Self.listBlockCount + Self.reserves

        try await Self.leave(needed - 1, in: &engine)
        let eventCount = disk.events.count
        await #expect(throws: StoreFailure.full(needing: needed)) { try await engine.put(document) }
        #expect(engine.freeBlockCount == needed - 1 && disk.events.count == eventCount)

        var roomier = try await disk.openEngine()
        try await Self.leave(needed, in: &roomier)
        let link = try await roomier.put(document)
        #expect(link.places.primary.isFragmented && roomier.freeBlockCount == Self.reserves)
    }

    /// Either copy of the list will do. With neither, or with a piece that is not whole, the object is damaged,
    /// and a cycle that cannot tell its pieces frees nothing.
    @Test func oneCopyOfTheListWillDo() async throws {
        let whole = try await HoledStore.disk(blockCount: Self.blockCount)
        var engine = try await whole.openEngine()
        let document = Self.document("large", blockCount: Self.largestBlockCount)
        let link = try await engine.put(document)
        _ = try await engine.commit([.put(EntryRow(name: "large", value: link))], onto: nil, of: Self.papers)
        let lists = link.places.copies.map { $0.block }
        let piece = try Self.descriptor(of: link, on: whole).runs[7].block

        for broken in [[lists[0]], [lists[1]], lists, [piece]] {
            let disk = SimulatedDisk(whole.blocks)
            var engine = try await disk.openEngine()

            for block in broken {
                var bytes = try disk.read(block, count: 1)
                bytes[70] ^= 1
                try disk.write(bytes, at: block)
            }

            if broken.count == 1 && broken != [piece] {
                #expect(try await engine.document(of: link) == document)
            } else {
                await #expect(throws: StoreFailure.damaged(block: lists[0])) { try await engine.document(of: link) }
            }

            guard broken == lists else {
                try await engine.reclaimAll()
                try await engine.checkNothingElseIsTaken(on: disk, "with \(broken) broken")
                continue
            }

            let free = engine.freeBlockCount
            await #expect(throws: StoreFailure.damaged(block: lists[0])) { try await engine.reclaimAll() }
            #expect(engine.freeBlockCount <= free && !engine.isReclaiming)
        }
    }

    /// Lists whose checksum is right and whose pieces are not: swapped, too long, one twice, the list's own
    /// block, one outside the pool, one too few.
    @Test func aListOfOtherPiecesIsDamage() async throws {
        let whole = try await HoledStore.disk(blockCount: Self.blockCount)
        var engine = try await whole.openEngine()
        let link = try await engine.put(Self.document("large", blockCount: 4))
        _ = try await engine.commit([.put(EntryRow(name: "large", value: link))], onto: nil, of: Self.papers)
        let pieces = try Self.descriptor(of: link, on: whole).runs.map { $0.rawValue }
        let lengthUnit: UInt64 = 1 << 48

        let wrong: [(name: String, pieces: [UInt64], isFoundByWalk: Bool)] = [
            ("swapped", [pieces[1], pieces[0], pieces[2], pieces[3]], false),
            ("too long", [pieces[0], pieces[1], pieces[2], pieces[3] + lengthUnit], true),
            ("twice", [pieces[0], pieces[1], pieces[2], pieces[2]], true),
            ("the list", [pieces[0], pieces[1], pieces[2], UInt64(link.places.primary.block)], true),
            ("a superblock", [pieces[0], pieces[1], pieces[2], 1], true),
            ("past the end", [pieces[0], pieces[1], pieces[2], UInt64(Self.blockCount)], true),
            ("too few", [pieces[0], pieces[1], pieces[2]], true),
        ]

        for (name, pieces, isFoundByWalk) in wrong {
            let disk = SimulatedDisk(whole.blocks)
            var engine = try await disk.openEngine()
            var list = try disk.read(link.places.primary.block, count: 1)
            var span = list.mutableSpan
            span.clear(56..<4_064)
            span.storeLittleEndian(UInt64(pieces.count), at: 56)

            for index in pieces.indices {
                span.storeLittleEndian(pieces[index], at: 64 + index * 8)
            }

            SHA256.digest(of: span.span.extracting(0..<4_064)).store(into: &span, at: 4_064)

            for copy in link.places.copies {
                try disk.write(list, at: copy.block)
            }

            let damage = StoreFailure.damaged(block: link.places.primary.block)
            await #expect(throws: damage, "\(name)") { try await engine.document(of: link) }

            if isFoundByWalk {
                await #expect(throws: damage, "\(name)") { try await engine.reclaimAll() }
            }
        }
    }

    /// Nine zones have holes alone, and the tenth is free: objects go in pieces until the search, which looks at
    /// eight zones at a time, has come to it.
    @Test func theSearchForARunGoesOnWhereItEnded() async throws {
        let zoneCount = 12, holedZoneCount = 9, count = 16
        let layout = try #require(StoreLayout(blockCount: zoneCount * StoreLayout.zoneBlockCount))
        let medium = SimulatedMedium(disk: SimulatedDisk(blockCount: layout.blockCount))
        var blocks = BlockMap(layout: layout, current: .initial, previous: .initial)

        // Twenty free blocks in each of the first zones, none beside another.
        for zone in 0..<holedZoneCount {
            let first = zone * StoreLayout.zoneBlockCount
            let free = (first..<first + StoreLayout.zoneBlockCount).clamped(to: layout.pool)
            let holes = free.upperBound - 40
            try await blocks.take(free.lowerBound..<holes, on: medium)

            for block in stride(from: holes, to: free.upperBound, by: 2) {
                try await blocks.take(block..<block + 1, on: medium)
            }
        }

        let first = try await blocks.takeRuns(of: count, leaving: 0, on: medium)
        #expect(first.count == count)
        let zones = Set(first.map { $0.lowerBound / StoreLayout.zoneBlockCount })
        #expect(zones == [7], "the last zone it looked at, and that alone")
        let second = try await blocks.takeRuns(of: count, leaving: 0, on: medium)
        #expect(second.map { $0.lowerBound / StoreLayout.zoneBlockCount } == [holedZoneCount])
    }

    /// Sessions, commits and cycles in any order in a store with holes alone, with a walk of little memory too,
    /// which forgets objects in pieces and finds them by their marks.
    @Test(arguments: 0..<8 as Range<UInt64>)
    func roomIsMadeBesideObjectsInPieces(seed: UInt64) async throws {
        let disk = try await HoledStore.disk(blockCount: 1_200)
        let limits = seed % 2 == 0 ? ReclaimLimits() : StoreEngine<SimulatedMedium>.smallLimits
        var trace = try await ReclaimTrace(on: disk, seed: seed + 500, limits: limits)

        for _ in 0..<700 {
            try await trace.goOn()
        }

        try await trace.checkSessions()
        #expect(trace.cycleCount > 1, "\(trace.cycleCount) cycles")
        try await trace.finish(holdsOn: seed % 3 == 0)
    }

    /// A walk that comes to many objects in pieces reads the list of one at a time: no step asks more of the disk
    /// than one object and one list do.
    @Test func aStepReadsOneListOfPieces() async throws {
        let disk = try await HoledStore.disk(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        var edits: [TreeEdit<EntryRow>] = []

        for number in 10..<30 {
            let link = try await engine.put(Self.document("\(number)", blockCount: 2))
            edits.append(.put(EntryRow(name: StoreName(stringLiteral: "entry \(number)"), value: link)))
        }

        _ = try await engine.commit(edits, onto: nil, of: Self.papers)
        engine.startReclaiming()
        var most = 0

        while engine.isReclaiming {
            let isWalking = engine.cycle?.walk != nil
            let before = disk.requestCount
            _ = try await engine.reclaim()
            most = isWalking && engine.cycle?.walk != nil ? max(most, disk.requestCount - before) : most
        }

        #expect(most == 2, "\(most) requests in a step")
    }

    /// The power goes at every write of a commit whose value lies in pieces, and of the cycle after it: the value
    /// is there whole, or the store is as it was.
    @Test func aLossOfPowerLeavesAnObjectInPiecesWholeOrNotThere() async throws {
        let before = try await HoledStore.disk(blockCount: Self.blockCount).blocks
        let disk = SimulatedDisk(before)
        var engine = try await disk.openEngine()
        let document = Self.document("large", blockCount: 5)
        _ = try await engine.commit(document, as: "large", of: Self.papers)
        disk.noteAnsweredCommit()
        try await engine.reclaimAll()
        var random = SeededGenerator(seed: 11)

        for eventCount in 0...disk.events.count {
            let loss = PowerLoss(after: disk.events.prefix(eventCount), on: before)

            for fates in loss.fates(count: 2, using: &random).shuffled(using: &random).prefix(3) {
                let left = SimulatedDisk(loss.disk(after: fates))
                var engine = try await left.openEngine()
                let head = try await engine.head(of: Self.papers)
                #expect(head != nil || loss.answeredCommitCount == 0)

                if let head {
                    #expect(try await engine.documents(in: head.entries) == ["large": document])
                }

                try await StoreEngine<SimulatedMedium>.checkNothingPublishedIsFree(on: left, "after \(eventCount)")
                try await engine.reclaimAll()
                try await engine.checkNothingElseIsTaken(on: left, "after \(eventCount) and a cycle")
            }
        }
    }
}
