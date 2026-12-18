/// The bundle's table, as the kernel reads it: one row for each program the image carries, which
/// names the program by its ID. An image may carry any of the programs, so a program's row is found
/// by its ID, never by its place among the programs.
///
/// The table is fixed when the kernel is linked. ``verify(rowCount:knownIDs:idOfRow:)`` checks it
/// once, before any program is started from it; ``row(of:rowCount:idOfRow:)`` then finds a program in
/// it. Both read a row's ID through `idOfRow`, and only for rows below `rowCount`.
public enum BundleTable {
    /// Checks the table: at most a row for each known program, each naming a known program, no two
    /// the same one.
    ///
    /// - Throws: ``BundleTableError``, for the first fault found; the count is checked before any
    ///   row is read.
    public static func verify(
        rowCount: UInt64, knownIDs: some Collection<UInt64>, idOfRow: (UInt64) -> UInt64
    ) throws(BundleTableError) {
        guard rowCount <= UInt64(knownIDs.count) else {
            throw .tooManyRows
        }

        for row in 0..<rowCount {
            let id = idOfRow(row)

            guard knownIDs.contains(id) else {
                throw .unknownID
            }

            for earlier in 0..<row where idOfRow(earlier) == id {
                throw .repeatedID
            }
        }
    }

    /// The row of program `id` in a verified table, or `nil` when the image does not carry it.
    public static func row(of id: UInt64, rowCount: UInt64, idOfRow: (UInt64) -> UInt64) -> UInt64? {
        (0..<rowCount).first { idOfRow($0) == id }
    }
}
