import Testing

@testable import StoreFormat

struct StoreLogTests {
    /// The collection the tests commit to.
    private static var notes: StoreName { "notes" }

    /// Blocks enough for every test but the one that fills them.
    private static let blockCount = 40

    /// A collection of one entry, the object of `digest`.
    private static func directory(_ digest: Digest) -> Directory {
        var directory = Directory()
        directory["first"] = digest
        return directory
    }

    @Test func aBlankDiskBecomesAnEmptyStoreThatOpensAgain() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        let formatted = try await disk.openStore()
        #expect(formatted.generation == 1)
        #expect(formatted.objectCount == 1, "the empty root")
        #expect(formatted.commitCount == 0)

        let requests = disk.events.count
        let opened = try await disk.openStore()
        #expect(opened.root == formatted.root)
        #expect(try await opened.collection(Self.notes) == nil)
        #expect(disk.events.count == requests + 1, "opening writes nothing, and flushes once")
    }

    @Test func aCommittedValueIsThereWhenTheStoreOpensAgain() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        let document = SampleDocument(title: "Hello", body: [UInt8](repeating: 9, count: 10_000))
        var log = try await disk.openStore()
        let digest = try await log.append(document)
        let committed = try await log.commit(Self.directory(digest), to: Self.notes)
        #expect(committed.revision == 1)

        let opened = try await disk.openStore()
        let collection = try #require(try await opened.collection(Self.notes))
        let found = try #require(collection.entries["first"])
        #expect(collection == committed)
        #expect(opened.commitCount == 1)
        #expect(try await opened.value(of: found, as: SampleDocument.self) == document)
    }

    @Test func eachCommitNamesTheRevisionBeforeItAndLeavesTheOtherCollectionsAlone() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        var log = try await disk.openStore()
        let digest = try await log.append(SampleDocument(title: "a"))
        let other = try await log.commit(Self.directory(digest), to: "other")
        let first = try await log.commit(Self.directory(digest), to: Self.notes)
        let second = try await log.commit(Directory(), to: Self.notes)

        let previous = try #require(second.previous)
        #expect(second.revision == 2)
        #expect(try await log.value(of: previous, as: StoreCollection.self) == first)
        #expect(try await log.collection("other") == other)
    }

    @Test func everyRevisionOfACollectionIsFoundAgainByItsNumber() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        var log = try await disk.openStore()
        var committed: [StoreCollection] = []

        for title in ["a", "b", "c"] {
            let digest = try await log.append(SampleDocument(title: title))
            committed.append(try await log.commit(Self.directory(digest), to: Self.notes))
            _ = try await log.commit(Self.directory(digest), to: "other")
        }

        let opened = try await disk.openStore()

        for collection in committed {
            #expect(try await opened.collection(Self.notes, revision: collection.revision) == collection)
        }

        #expect(try await opened.collection(Self.notes, revision: 0) == nil, "the empty one before the first")
        #expect(try await opened.collection("absent", revision: 0) == nil)
        await #expect(throws: StoreFailure.noSuchRevision) {
            try await opened.collection(Self.notes, revision: 4)
        }
        await #expect(throws: StoreFailure.noSuchRevision) {
            try await opened.collection("absent", revision: 1)
        }
    }

    @Test func anObjectTheStoreHoldsIsNotWrittenAgain() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        var log = try await disk.openStore()
        let digest = try await log.append(SampleDocument(title: "same"))
        let freeBlockCount = log.freeBlockCount
        let eventCount = disk.events.count

        #expect(try await log.append(SampleDocument(title: "same")) == digest)
        #expect(log.freeBlockCount == freeBlockCount)
        #expect(disk.events.count == eventCount)
    }

    @Test func anObjectThatLinksToOneTheStoreDoesNotHoldIsRefused() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        var log = try await disk.openStore()
        var document = SampleDocument(title: "linked")
        document.origin = ObjectID(SHA256.digest(of: [1].span))
        let eventCount = disk.events.count

        await #expect(throws: StoreFailure.absent) { try await log.append(document) }
        await #expect(throws: StoreFailure.absent) { try await log.publish(root: SHA256.digest(of: [1].span)) }
        #expect(disk.events.count == eventCount, "nothing was written")

        document.origin = ObjectID(try await log.append(SampleDocument(title: "origin")))
        _ = try await log.append(document)
    }

    @Test func aBufferThatIsNotTheBlocksOfOneObjectIsRefused() async throws {
        let medium = SimulatedMedium(disk: SimulatedDisk(blockCount: Self.blockCount))
        var log = try await StoreLog.open(medium)
        await #expect(throws: StoreFailure.refused(.damaged)) {
            try await log.append(try medium.makeBuffer(blockCount: 1)).digest
        }

        var tooLong = try medium.makeBuffer(blockCount: 2)
        let contents = try ObjectContents(encoding: SampleDocument(title: "one block"))
        tooLong.withMutableBytes { contents.store(into: &$0) }
        let bytes = tooLong.bytes
        await #expect(throws: StoreFailure.refused(.damaged)) {
            try await log.append(SimulatedMedium.Buffer(bytes: bytes)).digest
        }
    }

    @Test func whatLiesAfterAnObjectInItsBufferNeverReachesTheDisk() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        var log = try await disk.openStore()
        let contents = try ObjectContents(encoding: SampleDocument(title: "one block"))
        var bytes = SimulatedBlocks.blank
        var span = bytes.mutableSpan
        contents.store(into: &span)
        bytes[StoreGeometry.blockByteCount - 1] = 0x5a

        _ = try await log.append(SimulatedMedium.Buffer(bytes: bytes)).digest
        #expect(!disk.blocks.written.values.contains { $0.contains(0x5a) && $0.starts(with: bytes[..<64]) })
    }

    @Test func aFullStoreRefusesAndKeepsWhatItHas() async throws {
        // The superblocks, the empty root, and one commit of one value.
        let disk = SimulatedDisk(blockCount: 2 + 1 + 3)
        var log = try await disk.openStore()
        let digest = try await log.append(SampleDocument(title: "a"))
        let committed = try await log.commit(Self.directory(digest), to: Self.notes)
        #expect(log.freeBlockCount == 0)

        await #expect(throws: StoreFailure.full) { try await log.append(SampleDocument(title: "b")) }
        await #expect(throws: StoreFailure.full) { try await log.commit(Directory(), to: Self.notes) }
        #expect(try await log.collection(Self.notes) == committed)
        #expect(try await disk.openStore().collection(Self.notes) == committed)
    }

    // MARK: - Disks that are no store's

    @Test func aDiskThatForgetsOrIsTooSmallIsRefused() async {
        await #expect(throws: StoreFailure.notKept) {
            try await SimulatedDisk(blockCount: Self.blockCount, manner: .forgetful).openStore().root
        }
        await #expect(throws: StoreFailure.tooSmall) { try await SimulatedDisk(blockCount: 2).openStore().root }
    }

    /// Both superblocks broken, the second broken and the first of something else, or a first format
    /// with something after the superblock: each may have been a store.
    @Test func aDiskThatMayHoldDataIsRefusedAndLeftAsItIs() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        var log = try await disk.openStore()
        _ = try await log.commit(Directory(), to: Self.notes)
        var broken = disk.blocks
        broken[0][20] ^= 1
        broken[1][20] ^= 1

        var foreignFirst = SimulatedDisk(blockCount: Self.blockCount).blocks
        foreignFirst[0][100] = 1
        var foreignSecond = SimulatedDisk(blockCount: Self.blockCount).blocks
        foreignSecond[1][100] = 1

        for (blocks, block) in [(broken, 0), (foreignFirst, 0), (foreignSecond, 1)] {
            let disk = SimulatedDisk(blocks)
            await #expect(throws: StoreFailure.damaged(block: block)) { try await disk.openStore().root }
            #expect(disk.events.isEmpty, "nothing was written")
        }
    }

    @Test func aStoreLargerThanItsDiskIsRefused() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        _ = try await disk.openStore().root

        let cut = SimulatedDisk(disk.blocks.cut(to: disk.blockCount - 1))
        await #expect(throws: StoreFailure.damaged(block: 1)) { try await cut.openStore().root }
    }

    /// The disk changes what it was given after the store looked at it.
    @Test func anObjectThatChangedSinceTheStoreOpenedIsNotRead() async throws {
        let disk = SimulatedDisk(blockCount: Self.blockCount)
        var log = try await disk.openStore()
        let block = disk.blocks.count - log.freeBlockCount
        let digest = try await log.append(SampleDocument(title: "a"))
        var changed = disk.blocks[block]
        changed[ObjectHeader.byteCount + 4] ^= 1
        try disk.write(changed, at: block)

        await #expect(throws: StoreFailure.damaged(block: block)) {
            try await log.value(of: digest, as: SampleDocument.self)
        }
    }

    /// Every byte of every object the root reaches is covered by a digest. The empty root of the format,
    /// the first object, belongs to nothing once there was a commit, so nobody misses it.
    @Test func everyChangedByteTheRootReachesIsFoundWhenTheStoreOpens() async throws {
        let disk = SimulatedDisk(blockCount: 8)
        var log = try await disk.openStore()
        let digest = try await log.append(SampleDocument(title: "a"))
        _ = try await log.commit(Self.directory(digest), to: Self.notes)

        let blocks = disk.blocks
        let tail = blocks.count - log.freeBlockCount
        #expect(tail == 6)

        for block in StoreGeometry.superblockCount + 1..<tail {
            let bytes = blocks[block]
            let byteCount = try ObjectHeader(in: bytes.span).objectByteCount

            for index in 0..<byteCount {
                var changed = blocks
                changed[block][index] ^= 0x04
                var failure: StoreFailure?

                do {
                    _ = try await SimulatedDisk(changed).openStore().root
                } catch {
                    failure = error
                }

                // A changed object is another object. What is missing then is found at the first object
                // that links to it, or at the superblock whose root it was.
                guard case .damaged = failure else {
                    Issue.record(
                        "a store with byte \(index) of block \(block) changed gave \(String(describing: failure))")
                    return
                }
            }
        }
    }
}
