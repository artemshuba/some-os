import StoreFormat

/// What the cycles of one life of the storage domain came to, for its last line.
struct HousekeepingReport {
    /// The kibibytes of a block, in which the line counts what was freed.
    private static let kibibytesPerBlock = 4

    /// How many were finished.
    private(set) var cycleCount = 0

    /// How many older revisions they let go.
    private(set) var droppedRevisionCount = 0

    /// How many blocks they freed.
    private(set) var freedBlockCount = 0

    /// The line about it; nil when there was no cycle.
    var line: String? {
        cycleCount == 0
            ? nil
            : "made room \(cycleCount) times: \(freedBlockCount * Self.kibibytesPerBlock) KiB, "
                + "and \(droppedRevisionCount) old revisions went"
    }

    /// Adds what one came to.
    mutating func add(_ outcome: ReclaimOutcome) {
        cycleCount += 1
        droppedRevisionCount += outcome.droppedRevisionCount
        freedBlockCount += outcome.freedBlockCount
    }
}
