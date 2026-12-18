import Support
import Testing

/// The bundle's table checks and lookups (``BundleTable``) over tables written out here, read the
/// way the kernel reads its own: one ID per row, only below the count.
struct BundleTableTests {
    /// A table written out as its rows' IDs, which records every row read.
    private final class Table {
        /// The IDs of the programs at this revision.
        static let knownIDs = Array(UInt64(0)...24)

        /// The ID in each row.
        let ids: [UInt64]

        /// The rows read, in order.
        private(set) var reads: [UInt64] = []

        init(ids: [UInt64]) {
            self.ids = ids
        }

        func verify() throws(BundleTableError) {
            try BundleTable.verify(rowCount: UInt64(ids.count), knownIDs: Self.knownIDs, idOfRow: id(ofRow:))
        }

        func row(of id: UInt64) -> UInt64? {
            BundleTable.row(of: id, rowCount: UInt64(ids.count), idOfRow: self.id(ofRow:))
        }

        private func id(ofRow row: UInt64) -> UInt64 {
            reads.append(row)
            return ids[Int(row)]
        }
    }

    /// The ID of the `hello` probe.
    private static let hello: UInt64 = 8

    /// The ID of the version command.
    private static let version: UInt64 = 16

    /// The ID of the last program at this revision.
    private static let last: UInt64 = 24

    @Test func everyProgramInIDOrderIsFoundAtItsRow() throws {
        let table = Table(ids: Table.knownIDs)

        try table.verify()
        #expect(Table.knownIDs.map(table.row) == Table.knownIDs.map(Optional.some))
    }

    @Test func oneRowWithTheVersionCommandIsAtIndexZero() throws {
        let table = Table(ids: [Self.version])

        try table.verify()
        #expect(table.row(of: Self.version) == 0)
        #expect(table.row(of: 0) == nil)
        #expect(table.row(of: 1) == nil)
    }

    @Test func sparseIDsAreFoundAndTheRestAreAbsent() throws {
        let table = Table(ids: [Self.hello, Self.version, Self.last])

        try table.verify()
        #expect(table.row(of: Self.hello) == 0)
        #expect(table.row(of: Self.version) == 1)
        #expect(table.row(of: Self.last) == 2)
        #expect(table.row(of: 0) == nil)
        #expect(table.row(of: Self.last - 1) == nil)
    }

    @Test func anEmptyTableReadsNoRow() throws {
        let table = Table(ids: [])

        try table.verify()
        #expect(table.row(of: Self.version) == nil)
        #expect(table.reads.isEmpty)
    }

    @Test func noRowAtOrPastTheCountIsRead() throws {
        let table = Table(ids: [Self.hello, Self.version])

        try table.verify()
        _ = table.row(of: Self.last)
        #expect(table.reads.allSatisfy { $0 < 2 })
    }

    @Test func aRepeatedIDIsRefused() {
        let table = Table(ids: [Self.hello, Self.version, Self.hello])

        #expect(throws: BundleTableError.repeatedID) { try table.verify() }
    }

    @Test func anUnknownIDIsRefused() {
        let table = Table(ids: [Self.version, Self.last + 1])

        #expect(throws: BundleTableError.unknownID) { try table.verify() }
    }

    @Test func moreRowsThanProgramsAreRefusedBeforeAnyIsRead() {
        let table = Table(ids: Table.knownIDs + [0])

        #expect(throws: BundleTableError.tooManyRows) { try table.verify() }
        #expect(table.reads.isEmpty)
    }
}
