import Testing

@testable import StoreFormat

/// Which older revisions find room, against the same choice made with sets of blocks.
struct HistorySelectionTests {
    /// What the choice takes a revision for.
    private struct Candidate {
        /// Its collection.
        let name: StoreName

        /// The revision.
        let row: HistoryRow
    }

    /// The collections of the tests.
    private static let names: [StoreName] = ["letters", "notes", "pictures"]

    /// What `engine` chooses, with `limits`.
    private static func choices(
        of engine: inout StoreEngine<SimulatedMedium>,
        _ limits: ReclaimLimits = ReclaimLimits()
    ) async throws -> [StoreName: [UInt64]] {
        var selection = HistorySelection(of: engine.current, limits: limits.walk)
        engine.space.marks = BlockMarks(layout: engine.space.layout, pass: 1, pageLimit: limits.markPageCount)

        while try await selection.step(pins: engine.pins, in: &engine.space) {}

        engine.space.marks = nil
        var kept: [StoreName: [UInt64]] = [:]

        for choice in selection.choices {
            let rows = try await engine.history(of: choice.name).allRows(in: engine.space).map { $0.key }
            kept[choice.name] = choice.kept.filter { rows.contains($0) }
        }

        return kept
    }

    /// What stays in any case of `publication`: its state and the one before its last commit.
    private static func heads(of publication: Publication) -> [StoredLink] {
        [publication.state.heads] + (publication.previousState.map { [$0.heads] } ?? [])
    }

    /// Pins so much in `engine`'s store for `holder` that older revisions may take `allowance` blocks.
    private static func fill(
        _ engine: inout StoreEngine<SimulatedMedium>,
        for holder: PinHolder,
        on disk: SimulatedDisk,
        leaving allowance: Int
    ) async throws {
        let heads = heads(of: engine.current)
        var stayingCount = ReachedBlocks(from: heads + engine.pinnedLinks, on: disk.blocks).blocks.count

        // Both copies of an empty root each time.
        while HistorySelection.allowance(in: engine.space.layout, besides: stayingCount) > allowance {
            stayingCount += 2
            engine.pin(try await engine.space.place(HeadsRoot().encoded()), for: holder)
        }
    }

    /// Pins objects in `engine`'s store that are nowhere but in their links, and lead nowhere, so many that
    /// older revisions may take about `allowance` blocks.
    private static func claim(
        _ engine: inout StoreEngine<SimulatedMedium>,
        on disk: SimulatedDisk,
        leaving allowance: Int
    ) throws {
        let layout = engine.space.layout
        let used = ReachedBlocks(of: engine.publications, and: [], on: disk.blocks).blocks
        var stayingCount = ReachedBlocks(from: heads(of: engine.current), on: disk.blocks).blocks.count
        let size = StoreGeometry.maximumObjectBlockCount
        var holder = engine.makePinHolder()

        for (index, block) in stride(from: layout.pool.lowerBound, to: layout.pool.upperBound - size, by: size)
            .enumerated()
        {
            let excess = HistorySelection.allowance(in: layout, besides: stayingCount) - allowance
            let count = min(size, excess * 2)
            let isInOneZone =
                block / StoreLayout.zoneBlockCount == (block + size - 1) / StoreLayout.zoneBlockCount

            guard count > 0 else {
                return
            }

            guard isInOneZone, used.isDisjoint(with: block..<block + size) else {
                continue
            }

            // A holder looks through all it has for each more.
            if index % 64 == 0 {
                holder = engine.makePinHolder()
            }

            let places = LocationPair(primary: Locator(block: block, blockCount: count, hasLinks: false))
            engine.pin(StoredLink(digest: SHA256.digest(of: [UInt8]().span), places: places), for: holder)
            stayingCount += count
        }

        Issue.record("the store is too large to leave only \(allowance) blocks")
    }

    /// The blocks of every node of `tree`.
    private static func nodeBlocks<Row: TreeRow>(
        of tree: StoredTree<Row>,
        in engine: borrowing StoreEngine<SimulatedMedium>
    ) async throws -> Set<Int> {
        var blocks: Set<Int> = []
        var left: [(StoredLink, TreePosition<Row.Key>)] = tree.root.map { [($0, .root)] } ?? []

        while let (link, position) = left.popLast() {
            link.places.copies.forEach { blocks.formUnion($0.blocks) }

            if case .branch(let height, let children) = try await StoredTree<Row>.node(
                link, at: position, in: engine.space)
            {
                left += children.indices.map {
                    (children[$0].child, position.child($0, of: children, height: height))
                }
            }
        }

        return blocks
    }

    /// What should be chosen in `engine`'s store, and how many blocks the choice leaves of what older
    /// revisions may take; nil when so many revisions find no room that the choice stops early.
    private static func expected(
        of engine: borrowing StoreEngine<SimulatedMedium>,
        on disk: SimulatedDisk
    ) async throws -> (kept: [StoreName: [UInt64]], left: Int)? {
        let blocks = disk.blocks
        let current = engine.current
        var stays = ReachedBlocks(from: heads(of: current) + engine.pinnedLinks, on: blocks).blocks
        stays.formUnion(
            try await nodeBlocks(of: StoredTree<CollectionHistoryRow>(root: current.histories), in: engine))
        var candidates: [Candidate] = []

        for name in names {
            guard let head = try await engine.head(of: name) else {
                continue
            }

            let history = try await engine.history(of: name)
            stays.formUnion(try await nodeBlocks(of: history, in: engine))
            let ages = Set(AgeRule(head: head.revision))
            candidates += try await history.allRows(in: engine.space).filter { ages.contains($0.key) }
                .map { Candidate(name: name, row: $0) }
        }

        // The numbers of the design: a fifth of the pool, or half of what would be free without them.
        let layout = engine.space.layout
        let pool = layout.pool.count
        let reserve = 98 + max(98, (disk.blockCount + 63) / 64)
        var left = min(pool / 5, max(0, pool - stays.count - reserve) / 2)
        var kept: [StoreName: [UInt64]] = [:]
        var rejections: [StoreName: Int] = [:]
        var rejectedCount = 0

        for candidate in candidates.sorted(by: { $0.row.generation > $1.row.generation })
        where rejections[candidate.name, default: 0] < 8 {
            let more = ReachedBlocks(from: candidate.row.entries.map { [$0] } ?? [], on: blocks).blocks
                .subtracting(stays)

            if more.count <= left {
                left -= more.count
                stays.formUnion(more)
                kept[candidate.name, default: []].insert(candidate.row.key, at: 0)
                rejections[candidate.name] = 0
            } else {
                rejections[candidate.name, default: 0] += 1
                rejectedCount += more.count
            }
        }

        return rejectedCount < pool ? (kept, left) : nil
    }

    /// Stores with three collections, whose revisions share most of what they hold, some of it in other
    /// collections too, and are too large for all to stay.
    @Test func theChoiceIsTheOneMadeWithSets() async throws {
        var comparedCount = 0
        var droppedCount = 0

        for seed in 0..<24 as Range<UInt64> {
            var random = SeededGenerator(seed: seed)
            let disk = SimulatedDisk.marked(blockCount: 1_500)
            var engine = try await disk.openEngine()
            let holder = engine.makePinHolder()

            while engine.ordinaryFreeBlockCount > 60 {
                let name = Self.names[Int.random(in: 0..<3, using: &random)]
                let size = Int.random(in: 0..<4, using: &random) == 0 ? 50_000 : 2_000
                let document = SampleDocument(
                    title: "\(UInt64.random(in: 0..<40, using: &random))", body: [UInt8](repeating: 1, count: size))
                let entry = StoreName(stringLiteral: "entry \(Int.random(in: 0..<4, using: &random))")
                let committed = try await engine.commit(document, as: entry, of: name)

                if Int.random(in: 0..<40, using: &random) == 0, let entries = committed.entries {
                    engine.pin(entries, for: holder)
                }
            }

            guard let expected = try await Self.expected(of: engine, on: disk) else {
                continue
            }

            comparedCount += 1

            for limits in [ReclaimLimits(), StoreEngine<SimulatedMedium>.smallLimits] {
                let chosen = try await Self.choices(of: &engine, limits)

                for name in Self.names {
                    #expect(chosen[name] ?? [] == expected.kept[name] ?? [], "seed \(seed), \(name.text)")
                }
            }

            for name in Self.names {
                let head = try #require(try await engine.head(of: name)).revision
                droppedCount += AgeRule(head: head).reduce(0) { count, _ in count + 1 }
                droppedCount -= expected.kept[name]?.count ?? 0
            }
        }

        #expect(comparedCount > 12 && droppedCount > 100, "\(comparedCount) stores, \(droppedCount) dropped")
    }

    /// The newest older revision is too large, and what it shares with the next one is not counted as kept.
    /// Smaller ones before it fit, and one that takes nothing stays with no room left at all.
    @Test func aRevisionThatIsTooLargeMakesWayForOlderOnes() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let notes: StoreName = "notes"
        let shared = SampleDocument(title: "shared", body: [UInt8](repeating: 1, count: 60_000))
        _ = try await engine.commit(SampleDocument(title: "small"), as: "small", of: notes)
        let second = try await engine.commit(shared, as: "shared", of: notes)

        // A hundred and sixty blocks more than the one before, in one commit, and gone in the next.
        var edits: [TreeEdit<EntryRow>] = []

        for number in 0..<10 {
            let document = SampleDocument(title: "\(number)", body: [UInt8](repeating: 2, count: 60_000))
            edits.append(
                .put(EntryRow(name: StoreName(stringLiteral: "\(number)"), value: try await engine.put(document))))
        }

        _ = try await engine.commit(edits, onto: second.entries, of: notes)
        let first = try await engine.revision(1, of: notes)
        _ = try await engine.commit([], onto: first?.entries, of: notes)
        _ = try await engine.commit([], onto: first?.entries, of: notes)

        let pool = engine.space.layout.pool.count
        let allowance = HistorySelection.allowance(in: engine.space.layout, besides: 40)
        #expect(allowance < 165 && allowance > 20, "\(allowance) of \(pool)")
        #expect(try await Self.choices(of: &engine) == [notes: [1, 2, 4]])
        let outcome = try await engine.reclaimAll()
        #expect(outcome.droppedRevisionCount == 1 && outcome.freedBlockCount > 160)
        try await engine.checkNothingElseIsTaken(on: disk, "after the large one went")
    }

    /// With no room at all, revisions that lead to nothing of their own stay.
    @Test func aRevisionThatTakesNothingNeedsNoRoom() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let notes: StoreName = "notes"
        let holder = engine.makePinHolder()
        let first = try await engine.commit(SampleDocument(title: "first"), as: "entry", of: notes)
        _ = try await engine.commit(SampleDocument(title: "second"), as: "entry", of: notes)
        _ = try await engine.commit([], onto: first.entries, of: notes)
        _ = try await engine.commit([], onto: nil, of: notes)
        _ = try await engine.commit([], onto: first.entries, of: notes)

        try await Self.fill(&engine, for: holder, on: disk, leaving: 0)
        #expect(try await Self.choices(of: &engine) == [notes: [1, 3, 4]])
    }

    /// Every revision of a collection that was rewritten is as large as the last: after eight that find no
    /// room nobody looks at the others, small as they may be. Another collection's are looked at.
    @Test func afterEightInARowThatFindNoRoomTheOlderOnesGoUntried() async throws {
        let disk = SimulatedDisk.marked(blockCount: 16_000)
        var engine = try await disk.openEngine()
        let holder = engine.makePinHolder()
        _ = try await engine.commit(SampleDocument(title: "small"), as: "entry", of: "letters")
        _ = try await engine.commit(SampleDocument(title: "small too"), as: "entry", of: "letters")
        _ = try await engine.commit([], onto: nil, of: "notes")

        for number in 0..<10 {
            let document = SampleDocument(title: "\(number)", body: [UInt8](repeating: 1, count: 60_000))
            _ = try await engine.commit(document, as: "entry", of: "notes")
        }

        // Room for a few blocks, and not for sixteen.
        try await Self.fill(&engine, for: holder, on: disk, leaving: 8)
        // The newest of the older ones is the state before the last commit, which stays in any case.
        let chosen = try await Self.choices(of: &engine)
        #expect(chosen["notes"] == [10] && chosen["letters"] == [1])
    }

    /// Nine find no room, and one between them does, so the oldest is tried too. Revisions that went before are
    /// neither tried nor counted.
    @Test(arguments: [[], [9, 10]] as [[UInt64]])
    func oneThatFindsRoomHasOlderOnesTried(goneBefore: [UInt64]) async throws {
        let disk = SimulatedDisk.marked(blockCount: 16_000)
        var engine = try await disk.openEngine()
        let holder = engine.makePinHolder()
        let small: Set = [1, 7]

        for number in 1...13 {
            let body = [UInt8](repeating: 1, count: small.contains(number) ? 100 : 60_000)
            _ = try await engine.commit(SampleDocument(title: "\(number)", body: body), as: "entry", of: "notes")
        }

        if !goneBefore.isEmpty {
            try await engine.removeRevisions(goneBefore, of: "notes")
        }

        try await Self.fill(&engine, for: holder, on: disk, leaving: 8)
        #expect(try await Self.choices(of: &engine) == ["notes": [1, 7, 12]])
    }

    /// A revision that is turned down has blocks in two zones. Those in the second count in full for the
    /// next one, which finds no room either.
    @Test(arguments: [ReclaimLimits(), StoreEngine<SimulatedMedium>.smallLimits])
    func marksOfEveryZoneAreTakenBack(limits: ReclaimLimits) async throws {
        let disk = SimulatedDisk.marked(blockCount: 70_000)
        var engine = try await disk.openEngine()
        let near = try await engine.put(SampleDocument(title: "near", body: [UInt8](repeating: 1, count: 60_000)))
        // Nothing else has room in the first zone.
        try await engine.space.blocks.take(
            near.places.primary.blocks.upperBound..<StoreLayout.zoneBlockCount, on: engine.space.medium)
        let far = try await engine.put(SampleDocument(title: "far", body: [UInt8](repeating: 2, count: 60_000)))
        #expect(far.places.primary.block >= StoreLayout.zoneBlockCount)

        let first = try await engine.commit([.put(EntryRow(name: "far", value: far))], onto: nil, of: "notes")
        _ = try await engine.commit([.put(EntryRow(name: "near", value: near))], onto: first.entries, of: "notes")
        _ = try await engine.commit([], onto: nil, of: "notes")
        _ = try await engine.commit([], onto: nil, of: "notes")

        let largeCount = far.places.primary.blockCount
        try Self.claim(&engine, on: disk, leaving: largeCount - 4)
        #expect(try await Self.choices(of: &engine, limits) == ["notes": [3]])
    }

    /// Once as many blocks were gone through in vain as there are in the pool, nothing else is tried. With a
    /// fifth of them allowed that takes five revisions, here of as many collections that hold the same.
    @Test(arguments: [4, 5, 7])
    func theWorkForNothingIsBounded(largeCount: Int) async throws {
        let disk = SimulatedDisk.marked(blockCount: 3_000)
        var engine = try await disk.openEngine()
        _ = try await engine.commit(SampleDocument(title: "small"), as: "entry", of: "letters")
        _ = try await engine.commit([], onto: nil, of: "letters")
        var edits: [TreeEdit<EntryRow>] = []

        for number in 0..<40 {
            let document = SampleDocument(title: "\(number)", body: [UInt8](repeating: 1, count: 60_000))
            let name = StoreName(stringLiteral: "entry \(100 + number)")
            edits.append(.put(EntryRow(name: name, value: try await engine.put(document))))
        }

        let large = try await engine.commit(edits, onto: nil, of: "notes")
        _ = try await engine.commit([], onto: nil, of: "notes")

        for number in 1..<largeCount {
            let name = StoreName(stringLiteral: "notes \(number)")
            _ = try await engine.commit([], onto: large.entries, of: name)
            _ = try await engine.commit([], onto: nil, of: name)
        }

        // Nothing but their older revisions leads to the large ones.
        _ = try await engine.commit([], onto: nil, of: "pictures")
        let chosen = try await Self.choices(of: &engine)
        #expect(chosen["notes"] == [])
        #expect(chosen["letters"] == (largeCount < 5 ? [1] : []))
    }
}
