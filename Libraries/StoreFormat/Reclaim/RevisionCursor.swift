import _Concurrency

/// Where a cycle is in one collection's older revisions, from the newest of those the ``AgeRule`` keeps to
/// the oldest.
struct RevisionCursor: Sendable {
    /// The most revisions in a row that find no room before the older ones are dropped untried.
    ///
    /// After a large rewrite every older revision holds the same old tree, and each would be followed
    /// through all the room left before it is turned down.
    private static let maximumRejectionCount = 8

    /// What is decided so far.
    private(set) var choice: RevisionChoice

    /// The revision that is next; nil while ``isSearching`` and after the last.
    private(set) var upcoming: HistoryRow?

    /// The collection's older revisions.
    private let revisions: StoredTree<HistoryRow>

    /// The numbers the rule keeps after ``expected``.
    private var rule: AgeRule

    /// The number that is next, whether the collection has it or not; nil after the last.
    private var expected: UInt64?

    /// How many numbers the rule keeps before ``expected``.
    private var ordinal = 0

    /// How many in a row found no room.
    private var rejectionCount = 0

    /// Whether ``search(in:)`` has to find which revision is next.
    var isSearching: Bool { upcoming == nil && expected != nil }

    /// The start of the older revisions `revisions` of the collection `name`, whose newest is `head`.
    init(name: StoreName, head: UInt64, revisions: StoredTree<HistoryRow>) {
        choice = RevisionChoice(name: name, head: head)
        self.revisions = revisions
        rule = AgeRule(head: head)
        expected = rule.next()
    }

    /// Looks for the next revision the collection has and the rule keeps.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    mutating func search<Medium: StoreMedium & ~Copyable>(
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        guard let number = expected, let found = try await revisions.lastRow(before: number + 1, in: space) else {
            expected = nil
            return
        }

        while let number = expected, number > found.key {
            goOn()
        }

        if expected == found.key {
            upcoming = found
        }
    }

    /// Keeps the revision that is next, and goes on to the one after it.
    mutating func accept() {
        rejectionCount = 0
        goOn()
    }

    /// Drops the revision that is next, and goes on to the one after it, or drops all that are older when
    /// too many in a row were dropped.
    mutating func reject() {
        choice.drop(ordinal)
        rejectionCount += 1
        goOn()

        if rejectionCount >= Self.maximumRejectionCount {
            rejectRest()
        }
    }

    /// Drops every revision that was not tried.
    mutating func rejectRest() {
        choice.drop(from: ordinal)
        upcoming = nil
        expected = nil
    }

    /// Goes on to the next number the rule keeps.
    private mutating func goOn() {
        upcoming = nil
        expected = rule.next()
        ordinal += 1
    }
}
