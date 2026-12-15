/// Which older revisions of one collection are to stay, as one cycle chose when the collection's newest
/// was ``head``: of those the ``AgeRule`` keeps, the ones that were not dropped for the room they take.
///
/// It says nothing of the head, nor of any revision after it.
struct RevisionChoice: Equatable, Sendable {
    /// How many bits one word of ``dropped`` has.
    private static let wordBitCount = 64

    /// The collection.
    let name: StoreName

    /// Its newest revision when the choice began.
    let head: UInt64

    /// A bit for each revision the age rule keeps, the newest the lowest, also for those the collection
    /// does not have: one means it goes.
    private var dropped = [UInt64](repeating: 0, count: (AgeRule.maximumKeptCount + wordBitCount - 1) / wordBitCount)

    /// The revisions that stay, the oldest first.
    var kept: [UInt64] {
        var kept: [UInt64] = []

        for (ordinal, revision) in AgeRule(head: head).enumerated() where !isDropped(ordinal) {
            kept.append(revision)
        }

        return kept.reversed()
    }

    /// The choice for the collection `name` whose newest revision is `head`: all the age rule keeps.
    init(name: StoreName, head: UInt64) {
        self.name = name
        self.head = head
    }

    /// Drops the revision that comes `ordinal`-th of those the age rule keeps, from 0.
    mutating func drop(_ ordinal: Int) {
        dropped[ordinal / Self.wordBitCount] |= 1 << (ordinal % Self.wordBitCount)
    }

    /// Drops that revision and all older ones.
    mutating func drop(from ordinal: Int) {
        for ordinal in ordinal..<AgeRule.maximumKeptCount {
            drop(ordinal)
        }
    }

    /// Whether the revision that comes `ordinal`-th was dropped.
    private func isDropped(_ ordinal: Int) -> Bool {
        dropped[ordinal / Self.wordBitCount] & 1 << (ordinal % Self.wordBitCount) != 0
    }
}
