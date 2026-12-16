import CryptoKit
import Foundation
import Testing

@testable import StoreFormat

/// Writes stores to disk images, each with a text of what it should hold, for a decoder that shares no
/// code with the library: `make test-store-images` runs both.
@Suite(.enabled(if: StoreImages.directory != nil))
struct StoreImageTests {
    @Test func anEmptyStore() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        _ = try await disk.openEngine()
        try StoreImages.write(disk, as: "empty", StoreChronicle())
    }

    /// Everything a commit may do, in the demonstration's 3 MiB.
    @Test func aStoreOfManyKindsOfCommits() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        var chronicle = StoreChronicle()
        let origin = SampleDocument(title: "origin", body: [UInt8](repeating: 7, count: 9000))
        let originLink = try await engine.put(origin)
        var firstEntries: StoredLink?

        for number in 1...7 {
            var document = SampleDocument(title: "Grüße \(number)", changeCount: Int64(number))
            document.origin = number % 2 == 0 ? ObjectID(originLink.digest) : nil
            let link = try await engine.put(document, knowing: [originLink])
            let name = StoreName(stringLiteral: "entry \(number % 4)")
            var entries = chronicle.entries(of: "notes")
            entries[name] = document.described
            let head = try await engine.head(of: "notes")
            let row = try await engine.commit(
                [.put(EntryRow(name: name, value: link))], onto: head?.entries, of: "notes")
            chronicle.commit(entries, to: "notes")
            firstEntries = firstEntries ?? row.entries

            let page = SampleDocument(title: "page \(number)", isFinished: true)
            _ = try await engine.commit(page, as: "page", of: "diary", keepsHistory: false)
            chronicle.commit(["page": page.described], to: "diary", keepsHistory: false)
        }

        // A name removed, the way back to the first revision, and a collection with nothing in it.
        var entries = chronicle.entries(of: "notes")
        entries["entry 2"] = nil
        let head = try await engine.head(of: "notes")
        _ = try await engine.commit([.remove("entry 2")], onto: head?.entries, of: "notes")
        chronicle.commit(entries, to: "notes")
        _ = try await engine.commit([], onto: firstEntries, of: "notes")
        chronicle.commit(chronicle.entries(of: "notes", at: 1), to: "notes")
        _ = try await engine.commit([], onto: nil, of: "a void")
        chronicle.commit([:], to: "a void")

        try await engine.removeRevisions([2, 3], of: "notes")
        chronicle.removeRevisions([2, 3], of: "notes")

        // The state before the last commit outlives any number of publications that change no state.
        for _ in 0..<1000 {
            try await engine.checkpoint()
            chronicle.checkpoint()
        }

        try StoreImages.write(disk, as: "commits", chronicle)
    }

    /// Trees of several levels, and copies half of 64 GiB or 1 TiB apart.
    @Test(arguments: [1 << 24, 1 << 28])
    func aLargeStoreWithTallTrees(blockCount: Int) async throws {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var engine = try await disk.openEngine()
        var chronicle = StoreChronicle()
        let shared = SampleDocument(title: "shared")
        let link = try await engine.put(shared)
        let names = (0..<3000).map { StoreName(stringLiteral: "entry \(10_000 + $0)") }
        _ = try await engine.commit(names.map { .put(EntryRow(name: $0, value: link)) }, onto: nil, of: "notes")
        chronicle.commit(Dictionary(uniqueKeysWithValues: names.map { ($0, shared.described) }), to: "notes")

        for number in 0..<60 {
            let document = SampleDocument(title: "changed \(number)")
            let name = names[number * 47]
            var entries = chronicle.entries(of: "notes")
            entries[name] = document.described
            _ = try await engine.commit(document, as: name, of: "notes")
            chronicle.commit(entries, to: "notes")

            let other = StoreName(stringLiteral: "collection \(100 + number)")
            _ = try await engine.commit(document, as: "x", of: other)
            chronicle.commit(["x": document.described], to: other)
        }

        try StoreImages.write(disk, as: "tall-\(blockCount)", chronicle)
    }

    /// An object put in pieces by hand, and values too large for one object, of which the second revision has
    /// one changed, cut off and under another name.
    @Test func anObjectInPiecesAndALargeValue() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var opened = try await StoreOpening.open(
            SimulatedMedium(disk: disk), provision: .fresh(firstBlock: SimulatedDisk.firstBlock),
            keepsCopiesTogether: false)
        var chronicle = StoreChronicle()
        let document = SampleDocument(title: "in pieces", body: [UInt8](repeating: 5, count: 10_000))
        let pieces = try await Self.placeInPieces(document, in: &opened.space)

        // The blocks taken by hand become the store's with a publication of the same state.
        let base = opened.current
        let map = try await opened.space.blocks.write(to: opened.space.medium)
        try await opened.space.write(
            Publication(
                generation: 2, blockCount: base.blockCount, freeBlockCount: opened.space.blocks.freeBlockCount,
                sweptFreeBlockCount: base.sweptFreeBlockCount, map: map, predecessor: base.checksum,
                state: base.state, previousState: nil, histories: nil))
        chronicle.checkpoint()

        var engine = try await disk.openEngine()
        var bytes = (0..<2 * LargeValue.chunkByteCount + 100).map { UInt8(truncatingIfNeeded: $0 * $0 >> 3) }
        let large = try await engine.write(bytes, at: 0, to: LargeDraft(of: .empty))
        var edits = EntryEdits(limit: 3)
        #expect(edits.set("empty", to: .draft(LargeDraft(of: .empty))) == true)
        #expect(edits.set("large", to: .draft(large)) == true && edits.set("pieces", to: pieces) == true)
        let first = try await engine.commit(edits, onto: nil, of: "notes")
        chronicle.commit(
            ["empty": Self.described([]), "large": Self.described(bytes), "pieces": document.described], to: "notes")

        let changed = try await engine.write([1, 2, 3], at: UInt64(LargeValue.chunkByteCount) - 2, to: large)
        bytes.replaceSubrange(LargeValue.chunkByteCount - 2..<LargeValue.chunkByteCount + 1, with: [1, 2, 3])
        bytes = Array(bytes.prefix(100_000))
        edits = EntryEdits(limit: 2)
        #expect(edits.set("later", to: .draft(try await engine.truncate(changed, to: 100_000))) == true)
        #expect(edits.remove("large") == true)
        _ = try await engine.commit(edits, onto: first.entries, of: "notes")
        chronicle.commit(
            ["empty": Self.described([]), "later": Self.described(bytes), "pieces": document.described], to: "notes")
        try StoreImages.write(disk, as: "pieces", chronicle)
    }

    /// A store of traces, for the replayer to do in the kernel (`make test-storage-replay`). Each goes well here
    /// first, without a fault.
    @Test func aStoreOfTraces() async throws {
        let disk = SimulatedDisk.marked(blockCount: TraceRun.replayedBlockCount)
        var engine = try await disk.openEngine()
        var chronicle = StoreChronicle()
        var entries: [TreeEdit<EntryRow>] = []
        var descriptions: [StoreName: String] = [:]

        for number in 0..<TraceRun.replayedCount {
            let trace = TraceRun.replayedTrace(number)
            try await trace.play()
            let stored = StoredTrace(trace.steps)
            let contents = try ObjectContents(encoding: stored)
            let link = try await engine.put(
                try ClientObject(StoreEngine.buffer(of: contents)), knowing: KnownObjects(limit: 0)
            ).link
            let name = StoreName(stringLiteral: "trace.\(number)")
            entries.append(.put(EntryRow(name: name, value: link)))
            descriptions[name] = stored.described
        }

        _ = try await engine.commit(entries, onto: nil, of: "traces")
        chronicle.commit(descriptions, to: "traces")
        try StoreImages.write(disk, as: "traces", chronicle)
    }

    /// A store with holes alone, where the engine itself puts objects in pieces, one of them with links. The
    /// normal kernel boots on this image, too (`make test-storage-pieces`).
    @Test func aStoreWithHolesAlone() async throws {
        let disk = try await HoledStore.disk(blockCount: 768)
        var engine = try await disk.openEngine()
        var chronicle = StoreChronicle()
        let notes = try await engine.documents(in: try await engine.head(of: HoledStore.name)?.entries)
        chronicle.commit(notes.mapValues { $0.described }, to: HoledStore.name)

        let large = SampleDocument(title: "large", body: [UInt8](repeating: 7, count: 62_000))
        var follower = SampleDocument(title: "follower", body: [UInt8](repeating: 8, count: 6_000))
        follower.origin = try ObjectID(of: large)
        let largeLink = try await engine.put(large)
        let followerLink = try await engine.put(follower, knowing: [largeLink])
        #expect(largeLink.places.primary.isFragmented && followerLink.places.primary.isFragmented)

        _ = try await engine.commit(
            [.put(EntryRow(name: "follower", value: followerLink)), .put(EntryRow(name: "large", value: largeLink))],
            onto: nil, of: "papers")
        chronicle.commit(["follower": follower.described, "large": large.described], to: "papers")
        try StoreImages.write(disk, as: "holes", chronicle)
    }

    /// Writes `document` in as many pieces as it has blocks, each apart from the others.
    private static func placeInPieces(
        _ document: SampleDocument,
        in space: inout ObjectSpace<SimulatedMedium>
    ) async throws -> StoredLink {
        var bytes = try StoreEngine.buffer(of: document).bytes
        let header = try ObjectHeader(in: bytes.span)
        let blockCount = bytes.count / StoreGeometry.blockByteCount
        let primary = try await space.blocks.takeBlock(for: .primary, on: space.medium)
        let mirror = try await space.blocks.takeBlock(for: .mirror, on: space.medium)
        let places = LocationPair(
            primary: Locator(block: primary, blockCount: blockCount, hasLinks: false, isFragmented: true),
            mirror: Locator(block: mirror, blockCount: blockCount, hasLinks: false, isFragmented: true))
        var span = bytes.mutableSpan
        ObjectSeal.store(places, links: [], after: header, into: &span)
        var runs: [Locator] = []

        for index in 0..<blockCount {
            let first = index * StoreGeometry.blockByteCount
            let block = try await space.blocks.takeBlock(for: .primary, on: space.medium)
            _ = try await space.blocks.takeBlock(for: .primary, on: space.medium)
            try space.medium.disk.write(Array(bytes[first..<first + StoreGeometry.blockByteCount]), at: block)
            runs.append(Locator(block: block, blockCount: 1, hasLinks: false))
        }

        let digest = StoreFormat.SHA256.digest(of: bytes.span.extracting(0..<header.objectByteCount))
        let link = StoredLink(digest: digest, places: places)
        let descriptor = try #require(FragmentDescriptor(object: link, runs: runs))
        let block = SimulatedMedium.Buffer(bytes: SimulatedDisk.block { descriptor.store(into: &$0) })
        try await space.medium.writeCopies(block, at: BlockPair(primary: primary, mirror: mirror))
        return link
    }

    /// What the host's decoder says of a large value that holds `bytes`.
    private static func described(_ bytes: [UInt8]) -> String {
        let digest = CryptoKit.SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return "large, \(bytes.count) bytes, \(digest)"
    }
}
