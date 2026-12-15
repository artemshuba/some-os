import Testing

@testable import StoreFormat

struct StoreEngineTests {
    /// The collection the tests commit to.
    private static var notes: StoreName { "notes" }

    /// The blocks of the demonstration's store, 3 MiB.
    private static let blockCount = 768

    @Test func aMarkedExtentBecomesAnEmptyStoreThatOpensAgain() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        let formatted = try await disk.openEngine()
        #expect(formatted.current.generation == 1)
        #expect(formatted.current.previousState == nil)
        #expect(disk.blocks[FreshMark.block] == SimulatedBlocks.blank, "the mark is used up")

        let events = disk.events.count
        let requests = disk.requestCount
        let opened = try await disk.openEngine(provision: .existing)
        #expect(disk.requestCount - requests == 8, "six publications, a flush and a root")
        #expect(disk.events.count == events + 1, "opening writes nothing, and flushes once")
        #expect(opened.current == formatted.current)
        #expect(try await opened.head(of: Self.notes) == nil)
    }

    @Test func aCommittedValueIsThereWhenTheStoreOpensAgain() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var document = SampleDocument(title: "Hello", body: [UInt8](repeating: 9, count: 10_000))
        var engine = try await disk.openEngine()
        let origin = try await engine.put(SampleDocument(title: "before"))
        document.origin = ObjectID(origin.digest)
        let link = try await engine.put(document, knowing: [origin])
        let committed = try await engine.commit(
            [.put(EntryRow(name: "first", value: link))], onto: nil, of: Self.notes)
        #expect(committed.revision == 1)
        #expect(engine.current.generation == 2)

        let opened = try await disk.openEngine(provision: .existing)
        #expect(try await opened.head(of: Self.notes) == committed)
        #expect(try await opened.documents(in: committed.entries) == ["first": document])
    }

    @Test func everyRevisionIsFoundAgainAndCanBeGoneBackTo() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        var committed: [CollectionRow] = []

        for title in ["a", "b", "c"] {
            committed.append(try await engine.commit(SampleDocument(title: title), as: "first", of: Self.notes))
            _ = try await engine.commit(SampleDocument(title: title), as: "first", of: "other")
        }

        for row in committed {
            #expect(try await engine.revision(row.revision, of: Self.notes) == row.asHistory)
        }

        #expect(try await engine.revision(0, of: Self.notes) == nil, "the empty one before the first")
        #expect(try await engine.revision(before: 9, of: Self.notes) == 3)
        #expect(try await engine.revision(before: 3, of: Self.notes) == 2)
        #expect(try await engine.revision(before: 1, of: Self.notes) == nil)
        await #expect(throws: StoreFailure.noSuchRevision) { try await engine.revision(4, of: Self.notes) }
        await #expect(throws: StoreFailure.noSuchRevision) { try await engine.revision(1, of: "absent") }

        // Going back shares the older revision's tree, whatever its size.
        let back = try await engine.commit([], onto: committed[0].entries, of: Self.notes)
        #expect(back.revision == 4)
        #expect(back.entries == committed[0].entries)
        #expect(try await engine.revision(3, of: Self.notes) == committed[2].asHistory)
    }

    @Test func aCollectionKeepsItsHistoryOrNotAsItsFirstCommitSaid() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()

        for title in ["a", "b"] {
            _ = try await engine.commit(SampleDocument(title: title), as: "x", of: Self.notes, keepsHistory: false)
        }

        #expect(engine.current.histories == nil, "a store where nothing keeps its history has no tree for it")
        #expect(try await engine.revision(before: 2, of: Self.notes) == nil)
        await #expect(throws: StoreFailure.noSuchRevision) { try await engine.revision(1, of: Self.notes) }

        let before = engine.current
        await #expect(throws: StoreFailure.otherPolicy) {
            try await engine.commit([], onto: nil, of: Self.notes, keepsHistory: true)
        }
        #expect(engine.current == before)
        #expect(engine.hasEnded == false)
    }

    @Test func revisionsThatAreRemovedAreGoneAndTheOthersStay() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()

        for number in 1...5 {
            _ = try await engine.commit(SampleDocument(title: "\(number)"), as: "x", of: Self.notes)
        }

        let state = engine.current.state
        try await engine.removeRevisions([1, 3, 9], of: Self.notes)
        #expect(engine.current.state == state, "making room changes no state a client committed")
        #expect(try await engine.history(of: Self.notes).allRows(in: engine.space).map { $0.key } == [2, 4])
        #expect(try await engine.revision(before: 4, of: Self.notes) == 2)

        let generation = engine.current.generation
        try await engine.removeRevisions([1], of: Self.notes)
        #expect(engine.current.generation == generation, "nothing to remove, nothing to publish")

        try await engine.removeRevisions([2, 4], of: Self.notes)
        #expect(try await engine.history(of: Self.notes).root == nil)
        #expect(try await disk.openEngine().head(of: Self.notes)?.revision == 5)
    }

    /// A collection has no greatest number of entries, and one commit may change many.
    @Test func aCollectionHoldsThousandsOfEntries() async throws {
        let disk = SimulatedDisk.marked(blockCount: 1 << 15)
        var engine = try await disk.openEngine()
        let link = try await engine.put(SampleDocument(title: "shared"))
        let names = (0..<2000).map { StoreName(stringLiteral: "entry \($0 + 10_000)") }
        let full = try await engine.commit(
            names.map { .put(EntryRow(name: $0, value: link)) }, onto: nil, of: Self.notes)
        let half = try await engine.commit(
            names.prefix(1000).map { .remove($0) }, onto: full.entries, of: Self.notes)

        let opened = try await disk.openEngine()
        let left = try await StoredTree<EntryRow>(root: half.entries).allRows(in: opened.space)
        #expect(left.map { $0.key } == Array(names.suffix(1000)))
        #expect(try await opened.revision(1, of: Self.notes)?.entries == full.entries)
    }

    // MARK: - Refusals

    @Test func aKnownObjectIsNotWrittenAgainAndAnUnknownLinkIsRefused() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        let first = try await engine.put(SampleDocument(title: "same"))
        let events = disk.events.count
        #expect(try await engine.put(SampleDocument(title: "same"), knowing: [first]) == first)
        #expect(disk.events.count == events)

        var document = SampleDocument(title: "linked")
        document.origin = ObjectID(first.digest)
        await #expect(throws: StoreFailure.absent) { try await engine.put(document) }
        #expect(disk.events.count == events, "a digest alone opens nothing, though the store holds its object")

        let again = try await engine.put(SampleDocument(title: "same"))
        #expect(again.digest == first.digest)
        #expect(again.places != first.places, "nobody told its writer that the store has it")
    }

    @Test func onlyTheBlocksOfOneClientsObjectAreTaken() throws {
        let whole = try StoreEngine.buffer(of: SampleDocument(title: "a")).bytes
        let own = StoreEngine.buffer(of: try HeadsRoot().encoded().contents()).bytes
        let refused: [([UInt8], ObjectError)] = [
            (SimulatedBlocks.blank, .damaged), (whole + SimulatedBlocks.blank, .damaged), (own, .wrongSchema),
        ]

        for (bytes, error) in refused {
            #expect(throws: StoreFailure.refused(error)) {
                try ClientObject(SimulatedMedium.Buffer(bytes: bytes)).digest
            }
        }
    }

    /// What lies after the object in its writer's memory reaches no disk, and no address reaches the
    /// writer.
    @Test func nothingPassesBesideAnObject() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        var known = KnownObjects(limit: 4)
        let origin = try await engine.put(SampleDocument(title: "origin"))
        #expect(known.admit([origin]) == true)

        var document = SampleDocument(title: "a")
        document.origin = ObjectID(origin.digest)
        let clean = try StoreEngine.buffer(of: document).bytes
        let size = try ObjectHeader(in: clean.span).objectByteCount
        let dirty = clean[..<size] + repeatElement(0x5a, count: clean.count - size)

        // Written the first time, known the second: the buffer comes back as clean.
        for isWritten in [true, false] {
            let events = disk.events.count
            let object = try ClientObject(SimulatedMedium.Buffer(bytes: Array(dirty)))
            let stored = try await engine.put(object, knowing: known)
            let link = stored.link
            #expect(known.admit([link]) == true)
            #expect(disk.events.count == events + (isWritten ? 1 : 0))
            #expect(stored.takeBuffer().bytes == clean)
            #expect(!disk.blocks[link.places.primary.block].contains(0x5a))

            // Its links' places lie after it on the disk, and go to the reader beside the buffer.
            let read = try await engine.read(link, into: SimulatedMedium.Buffer(bytes: SimulatedBlocks.blank))
            #expect(read.links == [origin])
            #expect(read.takeBuffer().bytes == clean)
        }
    }

    /// A full store refuses, keeps its reserves and everything in it, and opens again.
    @Test func aFullStoreRefusesAndKeepsItsReserves() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        var committed: UInt64 = 0

        let refusal = await #expect(throws: StoreFailure.self) {
            while true {
                let body = [UInt8](repeating: UInt8(committed & 0xff), count: 20_000)
                let document = SampleDocument(title: "\(committed)", body: body)
                committed = try await engine.commit(document, as: "x", of: Self.notes).revision
            }
        }

        // It says how much must be free, and more than is.
        guard case .full(let needing) = refusal else {
            Issue.record("\(String(describing: refusal))")
            return
        }

        #expect(needing > engine.freeBlockCount && needing < engine.freeBlockCount + 40)
        #expect(committed > 20)
        #expect(engine.hasEnded == false)
        #expect(engine.space.blocks.freeBlockCount >= 196, "the working and the emergency reserve")

        let opened = try await disk.openEngine()
        #expect(try await opened.head(of: Self.notes)?.revision == committed)

        for revision in 1...committed {
            let entries = try await opened.revision(revision, of: Self.notes)?.entries
            #expect(try await opened.documents(in: entries)["x"]?.title == "\(revision - 1)")
        }
    }

    // MARK: - What a store keeps

    /// The store's two states outlive any number of publications that make room: the one before the last
    /// commit is there until the next commit.
    @Test func theStateBeforeTheLastCommitSurvivesMakingRoom() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        _ = try await engine.commit(SampleDocument(title: "A"), as: "x", of: Self.notes)
        _ = try await engine.commit(SampleDocument(title: "B"), as: "x", of: Self.notes)
        try await engine.removeRevisions([1], of: Self.notes)
        await #expect(throws: StoreFailure.noSuchRevision) { try await engine.revision(1, of: Self.notes) }

        let current = try #require(try await StoreAudit.pair(on: disk).first)
        let kept = try await StoreAudit(of: current, on: disk).poolBlocks
        let events = disk.events.count

        for round in 0..<1000 {
            try await engine.checkpoint()

            if round % 100 == 0 {
                engine = try await disk.openEngine()
                let previous = try #require(engine.current.previousState)
                let head = try await engine.head(of: Self.notes, in: previous)
                #expect(try await engine.documents(in: head?.entries)["x"]?.title == "A", "round \(round)")
            }
        }

        for case .write(let block, _) in disk.events[events...] {
            #expect(!kept.contains(block), "block \(block)")
        }

        _ = try await engine.commit(SampleDocument(title: "C"), as: "x", of: Self.notes)
        let previous = try #require(engine.current.previousState)
        let head = try await engine.head(of: Self.notes, in: previous)
        #expect(try await engine.documents(in: head?.entries)["x"]?.title == "B")
    }

    /// Whatever is published, nothing that the current publication or the one before it reaches is
    /// written over, and the maps say that all of it is in use.
    @Test(arguments: [768, 3 * 32_256 + 500])
    func noWriteTouchesWhatTwoPublicationsReach(blockCount: Int) async throws {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var engine = try await disk.openEngine()
        var random = SeededGenerator(seed: 11)

        for round in 0..<30 {
            var reached: Set<Int> = []

            for publication in try await StoreAudit.pair(on: disk) {
                let audit = try await StoreAudit(of: publication, on: disk)
                reached.formUnion(audit.blocks)

                for block in audit.poolBlocks {
                    #expect(try await engine.isTaken(block), "block \(block) in round \(round)")
                }
            }

            let events = disk.events.count

            switch Int.random(in: 0..<6, using: &random) {
            case 0: try await engine.checkpoint()
            case 1: try await engine.removeRevisions([UInt64(round / 4), UInt64(round / 2 + 1)], of: Self.notes)
            case 2: engine = try await disk.openEngine()
            default:
                let name = StoreName(stringLiteral: "entry \(round % 5)")
                _ = try await engine.commit(SampleDocument(title: "\(round)"), as: name, of: Self.notes)
            }

            for case .write(let block, _) in disk.events[events...] {
                #expect(!reached.contains(block), "block \(block) in round \(round)")
            }
        }
    }
}

extension StoreEngine where Medium == SimulatedMedium {
    /// Whether the maps of the store say that `block` is in use.
    func isTaken(_ block: Int) async throws(StoreFailure) -> Bool {
        var blocks = space.blocks
        return try await blocks.isTaken(block, on: space.medium)
    }
}
