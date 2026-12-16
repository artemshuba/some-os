/// What a store should hold, as far as a trace went: every revision that was committed, and what each session sees.
public struct TraceModel: Sendable {
    /// One revision of a collection.
    struct Revision: Sendable {
        /// Its number.
        let number: UInt64

        /// What its names stand for.
        let entries: TraceEntries
    }

    /// One session.
    struct Session: Sendable {
        /// Its collection.
        let collection: Int

        /// Whether it is a transaction.
        var isTransaction: Bool

        /// What it sees.
        var entries: TraceEntries
    }

    /// How many collections there are. The last keeps no older revisions.
    public static let collectionCount = 4

    /// How many sessions there are at once.
    public static let sessionCount = 4

    /// The sessions; nil where none is open.
    var sessions = [Session?](repeating: nil, count: TraceModel.sessionCount)

    /// Every revision of each collection that was committed, the oldest first. The store may have let an older one
    /// go: which, is not for a trace to say.
    private var revisions = [[Revision]](repeating: [], count: TraceModel.collectionCount)

    /// A store with nothing in it.
    init() {}

    /// Whether the collection `collection` keeps its older revisions.
    public static func keepsHistory(_ collection: Int) -> Bool {
        collection < collectionCount - 1
    }

    /// The number of the newest revision of `collection`; 0 when nothing was committed to it.
    public func newest(of collection: Int) -> UInt64 {
        revisions[collection].last?.number ?? 0
    }

    /// What revision `number` of `collection` holds, which for 0 is nothing; nil when there never was one.
    public func entries(of collection: Int, at number: UInt64) -> TraceEntries? {
        guard number > 0 else {
            return TraceEntries()
        }

        return revisions[collection].last { $0.number == number }?.entries
    }

    /// Whether a transaction on `collection` is open.
    func hasTransaction(on collection: Int) -> Bool {
        sessions.contains { session in
            guard let session else {
                return false
            }

            return session.isTransaction && session.collection == collection
        }
    }

    /// Notes that `entries` became the next revision of `collection`.
    mutating func commit(_ entries: TraceEntries, to collection: Int) {
        revisions[collection].append(Revision(number: newest(of: collection) + 1, entries: entries))
    }

    /// Notes that the newest revision of `collection` may not be there after all, and returns what it holds.
    mutating func takeBackCommit(to collection: Int) -> TraceEntries {
        guard let last = revisions[collection].popLast() else {
            preconditionFailure("a commit is taken back that was never made")
        }

        return last.entries
    }
}
