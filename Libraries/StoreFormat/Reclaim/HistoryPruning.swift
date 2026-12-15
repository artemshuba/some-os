import _Concurrency

/// Letting the older revisions go that were not chosen, some at a time.
struct HistoryPruning: Sendable {
    /// The most revisions that go at a time.
    private static let maximumBatchCount = 512

    /// The most leaves of a history one batch is looked for in.
    private static let maximumLeafCount = 16

    /// The collections left, the next one last.
    private var choices: [RevisionChoice]

    /// Which revisions of that one stay; nil until it was begun.
    private var kept: Set<UInt64>?

    /// The last revision of it that was looked at.
    private var lastRevision: UInt64?

    /// How many revisions go at a time, at most.
    private var batchCount = maximumBatchCount

    /// The collection whose older revisions are next; nil when there is none.
    var name: StoreName? { choices.last?.name }

    /// Letting everything go that `choices` drop.
    init(_ choices: [RevisionChoice]) {
        self.choices = choices.reversed()
    }

    /// The next revisions to go of `older`, which are those of the collection ``name`` as they are now. There
    /// may be none, and more after that.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    mutating func next<Medium: StoreMedium & ~Copyable>(
        of older: StoredTree<HistoryRow>,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> [UInt64] {
        guard let choice = choices.last else {
            return []
        }

        let kept = self.kept ?? Set(choice.kept)
        self.kept = kept
        var dropped: [UInt64] = []

        for _ in 0..<Self.maximumLeafCount {
            let rows = try await older.rows(after: lastRevision, in: space)

            for row in rows {
                // What was the newest when they were chosen, and all after it, were not chosen among.
                guard row.key < choice.head else {
                    break
                }

                if !kept.contains(row.key) {
                    guard dropped.count < batchCount else {
                        return dropped
                    }

                    dropped.append(row.key)
                }

                lastRevision = row.key
            }

            guard let last = rows.last, last.key < choice.head else {
                choices.removeLast()
                self.kept = nil
                lastRevision = nil
                break
            }
        }

        return dropped
    }

    /// Has fewer revisions go at a time from now on, when there was no room to let as many go; returns
    /// false when fewer are none.
    mutating func shrinkBatches() -> Bool {
        guard batchCount > 1 else {
            return false
        }

        batchCount /= 2
        return true
    }
}
