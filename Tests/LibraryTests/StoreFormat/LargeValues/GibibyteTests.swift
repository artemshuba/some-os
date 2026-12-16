import Testing

@testable import StoreFormat

/// A value of a gibibyte, all of it written and read.
struct GibibyteTests {
    /// The collection and the entry.
    private static var files: StoreName { "files" }

    /// The bytes of the value, and of one call.
    private static let byteCount: UInt64 = 1 << 30, size = LargeValue.maximumTransferByteCount

    /// How many tasks read it at once.
    private static let readerCount = 8

    /// How many of the value's bytes, one after another, are the same word again and again.
    private static let runByteCount: UInt64 = 4096

    /// The word at `offset` of the value: another for each run of 4 KiB.
    private static func word(at offset: UInt64) -> UInt64 {
        var random = SeededGenerator(seed: offset / runByteCount)
        return random.next()
    }

    /// The value's bytes `range`, which starts and ends with a whole word or at the value's end.
    private static func bytes(_ range: Range<UInt64>) -> [UInt8] {
        var bytes: [UInt8] = []
        var offset = range.lowerBound
        bytes.reserveCapacity(range.count)

        while offset < range.upperBound {
            let end = min(range.upperBound, (offset / runByteCount + 1) * runByteCount)
            let word = word(at: offset)

            for _ in 0..<(end - offset) / 8 {
                withUnsafeBytes(of: word) { bytes.append(contentsOf: $0) }
            }

            offset = end
        }

        return bytes
    }

    /// Reads the bytes `range` of `value` a call at a time, and returns how many calls found something else than
    /// was written.
    private static func mismatchCount(
        in range: Range<UInt64>,
        of value: LargeValue,
        on medium: PackedMedium
    ) async throws -> Int {
        let engine = try await StoreEngine.open(medium)
        var count = 0

        for offset in stride(from: range.lowerBound, to: range.upperBound, by: size) {
            let expected = bytes(offset..<min(range.upperBound, offset + UInt64(size)))
            let found = try await engine.read(
                value, at: offset, count: expected.count, into: try medium.makeBuffer(blockCount: 16))
            count += found.bytes[..<expected.count] == expected[...] ? 0 : 1
        }

        return count
    }

    /// Every byte is what was written, through 16,413 pieces in a tree of three levels. One edit then writes 24
    /// blocks for the value, 96 KiB, and the commit around it a few more, however large the value is.
    @Test func aGibibyteIsWrittenReadAndEdited() async throws {
        let blockCount = 1 << 20
        let mark = SimulatedDisk.marked(blockCount: blockCount).blocks[0]
        let medium = PackedMedium(blockCount: blockCount, first: mark)
        var engine = try await StoreEngine.open(medium, provision: .fresh(firstBlock: SimulatedDisk.firstBlock))
        var draft = LargeDraft(of: .empty)

        for offset in stride(from: 0, to: Self.byteCount, by: Self.size) {
            let bytes = Self.bytes(offset..<min(Self.byteCount, offset + UInt64(Self.size)))
            draft = try await engine.write(
                StoreEngine<SimulatedMedium>.buffer(holding: bytes[...]), count: bytes.count, at: offset, to: draft)
        }

        #expect(draft.value.byteCount == Self.byteCount)
        #expect(draft.value.chunkCount == 16_413)
        var edits = EntryEdits(limit: 1)
        #expect(edits.set("file", to: .draft(draft)) == true)
        let entries = try await engine.commit(edits, onto: nil, of: Self.files).entries
        let link = try #require(try await engine.value(of: "file", in: entries))
        let value = try await engine.largeValue(of: link)

        let mismatchCount = try await withThrowingTaskGroup(of: Int.self) { group in
            let share = (value.chunkCount / UInt64(Self.readerCount) + 1) * UInt64(Self.size)

            for start in stride(from: 0, to: Self.byteCount, by: Int(share)) {
                group.addTask {
                    try await Self.mismatchCount(
                        in: start..<min(Self.byteCount, start + share), of: value, on: medium)
                }
            }

            return try await group.reduce(0, +)
        }

        #expect(mismatchCount == 0)

        let count = medium.writeCount
        let edited = try await engine.write(
            StoreEngine<SimulatedMedium>.buffer(holding: [1, 2, 3]), count: 3, at: Self.byteCount / 2,
            to: LargeDraft(of: value))
        let editWriteCount = medium.writeCount - count
        #expect(edits.set("file", to: .draft(edited)) == true)
        _ = try await engine.commit(edits, onto: entries, of: Self.files)
        let commitWriteCount = medium.writeCount - count - editWriteCount
        #expect(editWriteCount + 2 == 24, "a piece, a path and the value's object, both twice")
        #expect(commitWriteCount - 2 <= 24, "the commit around it: \(commitWriteCount - 2)")
    }
}
