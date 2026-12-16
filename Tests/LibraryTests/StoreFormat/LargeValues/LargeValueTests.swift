import Testing

@testable import StoreFormat

/// Values of more bytes than an object holds, read and written a run at a time.
struct LargeValueTests {
    /// The collection.
    private static var files: StoreName { "files" }

    /// The bytes of a piece.
    private static let size = LargeValue.chunkByteCount

    /// Lengths around the ends of pieces.
    private static let lengths = [1, 4_032, 4_033, size - 1, size, size + 1, 2 * size, 3 * size + 100]

    // MARK: - Runs and pieces

    @Test func aRunLiesInOnePieceOrTwo() {
        #expect(ChunkPart.parts(of: 0, at: 5).isEmpty)
        #expect(ChunkPart.parts(of: Self.size, at: 0) == [ChunkPart(index: 0, bytes: 0..<Self.size, start: 0)])
        #expect(
            ChunkPart.parts(of: 10, at: UInt64(Self.size) - 4) == [
                ChunkPart(index: 0, bytes: Self.size - 4..<Self.size, start: 0),
                ChunkPart(index: 1, bytes: 0..<6, start: 4),
            ])

        let last = UInt64.max / UInt64(Self.size)
        #expect(ChunkPart.parts(of: 1, at: .max - 1).map { $0.index } == [last])
        #expect(LargeValue.chunkCount(forByteCount: .max) == last + 1)
        #expect(LargeValue.chunkCount(forByteCount: 0) == 0)
        #expect(LargeValue.byteCount(ofChunk: 1, in: UInt64(Self.size)) == 0)
    }

    /// A value is what was written, whatever its length, before its commit and after the store is opened again.
    @Test(arguments: lengths)
    func aValueIsWhatWasWritten(length: Int) async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let bytes = sampleBytes(length, seed: UInt64(length))
        let draft = try await engine.write(bytes, at: 0, to: LargeDraft(of: .empty))
        #expect(draft.value.byteCount == UInt64(length))
        #expect(try await engine.bytes(of: draft.value) == bytes)
        #expect(try await engine.head(of: Self.files) == nil, "nobody else sees it")

        _ = try await engine.commit(draft, as: "file", of: Self.files)
        let reopened = try await disk.openEngine()
        let entries = try await reopened.head(of: Self.files)?.entries
        let found = try #require(try await reopened.largeValue(of: "file", in: entries))
        #expect(found == draft.value)
        #expect(try await reopened.bytes(of: found) == bytes)
        #expect(try await reopened.bytes(of: found, at: UInt64(length) - 1, count: 10) == [bytes[length - 1]])
        #expect(try await reopened.bytes(of: found, at: UInt64(length), count: 10) == [])
        #expect(try await reopened.bytes(of: found, at: .max, count: 10) == [])
    }

    /// No bytes are a value, too, with no piece; it takes the two blocks of its object.
    @Test func aValueMayBeEmpty() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let free = engine.freeBlockCount
        let nothing = try await engine.write(Self.buffer([]), count: 0, at: 0, to: LargeDraft(of: .empty))
        #expect(nothing == LargeDraft(of: .empty))
        #expect(engine.freeBlockCount == free)

        _ = try await engine.commit(nothing, as: "file", of: Self.files)
        let entries = try await engine.head(of: Self.files)?.entries
        #expect(try await engine.largeValue(of: "file", in: entries) == .empty)
        try await engine.checkEverythingReachedIsWhole()

        let written = try await engine.write([1, 2, 3], at: 0, to: nothing)
        #expect(try await engine.truncate(written, to: 0).value == .empty)
    }

    /// What is asked for outside a value, or is more than a call moves, writes nothing.
    @Test func whatIsOutOfRangeChangesNothing() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let draft = try await engine.write(sampleBytes(100, seed: 1), at: 0, to: LargeDraft(of: .empty))
        let count = disk.events.count
        let most = LargeValue.maximumTransferByteCount
        let writes: [(count: Int, offset: UInt64, room: Int)] = [
            (1, 101, 1), (0, 101, 1), (-1, 0, 1), (most + 1, 0, most + 1), (4097, 0, 4096), (1, .max, 1),
        ]

        for (count, offset, room) in writes {
            await #expect(throws: StoreFailure.outOfRange, "\(count) bytes at \(offset)") {
                try await engine.write(Self.buffer([], room: room), count: count, at: offset, to: draft)
            }
        }

        for count in [-1, most + 1, 4097] {
            await #expect(throws: StoreFailure.outOfRange) {
                try await engine.read(draft.value, at: 0, count: count, into: Self.buffer([])).bytes
            }
        }

        await #expect(throws: StoreFailure.outOfRange) { try await engine.truncate(draft, to: 101) }
        #expect(try await engine.truncate(draft, to: 100) == draft)
        #expect(disk.events.count == count)
    }

    /// Blocks for `room` bytes that start with `bytes`.
    private static func buffer(_ bytes: [UInt8], room: Int = 1) -> SimulatedMedium.Buffer {
        StoreEngine.buffer(holding: bytes[...], byteCount: room)
    }

    // MARK: - Against a model

    /// A value does what an array does under runs written over it and at its end, and cut off it. What it was
    /// before each stays readable.
    @Test(arguments: 0..<6 as Range<UInt64>)
    func aValueDoesWhatAnArrayDoes(seed: UInt64) async throws {
        var random = SeededGenerator(seed: seed)
        let disk = SimulatedDisk.marked(blockCount: 1 << 15)
        var engine = try await disk.openEngine()
        var draft = LargeDraft(of: .empty)
        var model: [UInt8] = []

        for round in 0..<60 {
            let before = (draft: draft, model: model)

            if Int.random(in: 0..<6, using: &random) == 0 {
                model = Array(model.prefix(Int.random(in: 0...model.count, using: &random)))
                draft = try await engine.truncate(draft, to: UInt64(model.count))
            } else {
                let isAppended = Bool.random(using: &random)
                let offset = isAppended ? model.count : Int.random(in: 0...model.count, using: &random)
                let longest = Bool.random(using: &random) ? 300 : LargeValue.maximumTransferByteCount
                let bytes = sampleBytes(.random(in: 0...longest, using: &random), seed: random.next())
                model.replaceSubrange(offset..<min(model.count, offset + bytes.count), with: bytes)
                draft = try await engine.write(bytes, at: UInt64(offset), to: draft)
            }

            #expect(draft.value.byteCount == UInt64(model.count))
            let offset = Int.random(in: 0...model.count, using: &random)
            let found = try await engine.bytes(of: draft.value, at: UInt64(offset), count: 70_000)
            #expect(found == Array(model[offset...].prefix(70_000)), "round \(round)")

            if round % 10 == 9 {
                #expect(try await engine.bytes(of: draft.value) == model, "round \(round)")
                #expect(try await engine.bytes(of: before.draft.value) == before.model, "before round \(round)")
                _ = try await draft.value.chunks.levelCounts(in: engine.space)
                let rows = try await draft.value.chunks.allRows(in: engine.space)
                #expect(rows.map { $0.key } == Array(0..<draft.value.chunkCount))
            }
        }
    }

    // MARK: - Commits

    /// A commit changes large values and others at once, each revision keeps its own, and going back to one
    /// brings its values back.
    @Test func revisionsKeepTheirValues() async throws {
        let disk = SimulatedDisk.marked(blockCount: 4096)
        var engine = try await disk.openEngine()
        let bytes = sampleBytes(3 * Self.size, seed: 1)
        let first = try await engine.write(bytes, at: 0, to: LargeDraft(of: .empty))
        let note = try await engine.put(SampleDocument(title: "a note"))
        var edits = EntryEdits(limit: 4)
        #expect(edits.set("b", to: .draft(first)) == true && edits.set("a", to: note) == true)
        #expect(edits.set("d", to: .draft(LargeDraft(of: .empty))) == true && edits.remove("c") == true)
        let one = try await engine.commit(edits, onto: nil, of: Self.files)

        let link = try #require(try await engine.value(of: "b", in: one.entries))
        let base = LargeDraft(of: try await engine.largeValue(of: link))
        let changed = try await engine.write([7, 7, 7], at: UInt64(Self.size) - 1, to: base)
        let two = try await engine.commit(try await engine.truncate(changed, to: 70_000), as: "b", of: Self.files)
        var expected = bytes
        expected.replaceSubrange(Self.size - 1..<Self.size + 2, with: [7, 7, 7])

        let three = try await engine.commit(EntryEdits(limit: 0), onto: one.entries, of: Self.files)
        #expect([one, two, three].map { $0.revision } == [1, 2, 3])
        let reopened = try await disk.openEngine()

        for (revision, wanted) in [(1, bytes), (2, Array(expected.prefix(70_000))), (3, bytes)] as [(UInt64, [UInt8])] {
            let entries = try await reopened.revision(revision, of: Self.files)?.entries
            let found = try #require(try await reopened.largeValue(of: "b", in: entries))
            #expect(try await reopened.bytes(of: found) == wanted, "revision \(revision)")
            #expect(try await reopened.value(of: "a", in: entries)?.digest == note.digest)
            #expect(try await reopened.largeValue(of: "d", in: entries) == .empty)
        }
    }

    /// The price of one edit in a value of several levels: a piece, the path to it twice and the value's object
    /// twice. Cutting thousands of pieces off takes no more than a path and its neighbors.
    @Test func anEditWritesOnePieceAndOnePath() async throws {
        let disk = SimulatedDisk.marked(blockCount: 1 << 24)
        var engine = try await disk.openEngine(keepsCopiesTogether: true)
        let piece = try await engine.write(sampleBytes(Self.size, seed: 3), at: 0, to: LargeDraft(of: .empty))
        let row = try #require(try await piece.value.chunks.row(0, in: engine.space))
        let rows = (0..<6000 as Range<UInt64>).map { TreeEdit.put(ChunkRow(index: $0, chunk: row.chunk)) }
        let chunks = try await StoredTree<ChunkRow>(root: nil).applying(rows, in: &engine.space)
        #expect(try await chunks.levelCounts(in: engine.space).count == 3)
        let value = LargeDraft(of: LargeValue(byteCount: 6000 * UInt64(Self.size), chunks: chunks))

        let free = engine.freeBlockCount
        let edited = try await engine.write([1], at: 3000 * UInt64(Self.size) + 5, to: value)
        #expect(free - engine.freeBlockCount == 16 + 3 * 2)

        for count in [1, 2, 71, 72, 2500, 5999] as [UInt64] {
            let free = engine.freeBlockCount
            let cut = try await engine.truncate(edited, to: count * UInt64(Self.size) - 10)
            #expect(free - engine.freeBlockCount <= 16 + 3 * 2 * 2, "\(count) pieces left")
            #expect(try await cut.value.chunks.allRows(in: engine.space).count == count)
            _ = try await cut.value.chunks.levelCounts(in: engine.space)
        }
    }
}
