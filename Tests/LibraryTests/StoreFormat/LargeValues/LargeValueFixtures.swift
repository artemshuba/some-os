import Testing

@testable import StoreFormat

extension StoreEngine where Medium == SimulatedMedium {
    /// Puts `bytes` into the value of `draft` from `offset` on, in as many calls as that takes.
    mutating func write(
        _ bytes: [UInt8],
        at offset: UInt64,
        to draft: LargeDraft
    ) async throws(StoreFailure) -> LargeDraft {
        var draft = draft

        for start in stride(from: 0, to: bytes.count, by: LargeValue.maximumTransferByteCount) {
            let count = min(bytes.count - start, LargeValue.maximumTransferByteCount)
            draft = try await write(
                Self.buffer(holding: bytes[start..<start + count]), count: count, at: offset + UInt64(start),
                to: draft)
        }

        return draft
    }

    /// The `count` bytes of `value` from `offset` on, or as many as it has, in as many calls as that takes.
    func bytes(of value: LargeValue, at offset: UInt64 = 0, count: Int = .max) async throws(StoreFailure) -> [UInt8] {
        var bytes: [UInt8] = []

        while true {
            let position = offset + UInt64(bytes.count)
            let wanted = min(count - bytes.count, LargeValue.maximumTransferByteCount)
            let found = value.readableByteCount(wanted, at: position)

            guard found > 0 else {
                return bytes
            }

            let buffer = try await read(
                value, at: position, count: wanted, into: Self.buffer(holding: [], byteCount: wanted))
            bytes += buffer.bytes[..<found]
        }
    }

    /// Commits `draft` as the entry `entry` of the newest revision of the collection `name`.
    mutating func commit(
        _ draft: LargeDraft,
        as entry: StoreName,
        of name: StoreName,
        keepsHistory: Bool = true
    ) async throws(StoreFailure) -> CollectionRow {
        var edits = EntryEdits(limit: 1)
        #expect(edits.set(entry, to: .draft(draft)) == true)
        return try await commit(edits, onto: try await head(of: name)?.entries, of: name, keepsHistory: keepsHistory)
    }

    /// The large value the entry `entry` stands for in `entries`; nil when there is no such entry.
    func largeValue(of entry: StoreName, in entries: StoredLink?) async throws(StoreFailure) -> LargeValue? {
        guard let link = try await value(of: entry, in: entries) else {
            return nil
        }

        #expect(link.isLargeValue)
        return try await largeValue(of: link)
    }

    /// Blocks that start with `bytes` and hold at least `byteCount`.
    static func buffer(holding bytes: ArraySlice<UInt8>, byteCount: Int = 0) -> SimulatedMedium.Buffer {
        let blockCount = max(1, StoreGeometry.blockCount(for: max(bytes.count, byteCount)))
        let rest = blockCount * StoreGeometry.blockByteCount - bytes.count
        return SimulatedMedium.Buffer(bytes: Array(bytes) + [UInt8](repeating: 0xee, count: rest))
    }
}

/// `count` bytes that differ for each `seed`, and from one piece of a value to the next.
func sampleBytes(_ count: Int, seed: UInt64) -> [UInt8] {
    var random = SeededGenerator(seed: seed)
    var bytes: [UInt8] = []
    bytes.reserveCapacity(count + UInt64.bitWidth / UInt8.bitWidth)

    while bytes.count < count {
        withUnsafeBytes(of: random.next()) { bytes.append(contentsOf: $0) }
    }

    return Array(bytes.prefix(count))
}
