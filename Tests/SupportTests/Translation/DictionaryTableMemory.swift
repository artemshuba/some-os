import Support

/// Table pages kept in a dictionary, for host tests of ``TranslationTables``: every entry starts as
/// zero, an invalid descriptor, and every write is logged in order.
///
/// The entries live in a shared ``Storage``, so a test keeps a handle on them after the tree has
/// taken the memory.
struct DictionaryTableMemory: TableMemory {
    /// One write: the table, the entry and the value written.
    struct Write: Equatable {
        let table: PhysicalAddress
        let index: Int
        let value: UInt64
    }

    /// The entries and the write log.
    final class Storage {
        /// The entries written so far, by the byte address of the entry.
        var entries: [UInt64: UInt64] = [:]

        /// Every write, oldest first.
        var writes: [Write] = []
    }

    /// Where the entries are kept; the test holds the same object.
    let storage = Storage()

    func entry(_ index: Int, ofTableAt table: PhysicalAddress) -> UInt64 {
        storage.entries[Self.key(index, table)] ?? 0
    }

    mutating func setEntry(_ index: Int, ofTableAt table: PhysicalAddress, to value: UInt64) {
        precondition(index >= 0 && index < TranslationGeometry.entriesPerTable, "an index inside one table")
        storage.entries[Self.key(index, table)] = value
        storage.writes.append(Write(table: table, index: index, value: value))
    }

    private static func key(_ index: Int, _ table: PhysicalAddress) -> UInt64 {
        table.rawValue + UInt64(index) * UInt64(MemoryLayout<UInt64>.size)
    }
}

/// Hands out page frames for new tables from a run of consecutive pages, then nothing.
struct CountedFrameSource: TableFrameSource {
    /// The frames given so far, oldest first.
    private(set) var given: [PhysicalAddress] = []

    private var next: PhysicalAddress
    private var left: Int

    /// A source of `count` frames, consecutive from `first`.
    init(first: PhysicalAddress = PhysicalAddress(0x7000_0000), count: Int = 16) {
        next = first
        left = count
    }

    mutating func takeTableFrame() -> PhysicalAddress? {
        guard left > 0 else {
            return nil
        }

        let frame = next
        next = next.advanced(by: PageGeometry.pageByteCount)
        left -= 1
        given.append(frame)
        return frame
    }
}
