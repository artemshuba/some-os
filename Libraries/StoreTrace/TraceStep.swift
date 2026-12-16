/// One step of a trace: something that happens to a store, as plain data.
///
/// Its numbers are no names or revisions: what they choose is worked out from what is there when the step comes
/// (``TraceRunner``), by remainders. So every sequence of steps is a trace, and one without some of its steps too.
public struct TraceStep: Equatable, Sendable {
    /// What happens.
    public enum Kind: UInt8, CaseIterable, Sendable {
        /// A session begins a transaction, on a collection that has none.
        case begin

        /// A session opens a revision to read, the newest or an older one.
        case open

        /// A session ends.
        case close

        /// A session reads all it sees.
        case check

        /// A transaction stores a document under a name, which may link to another.
        case put

        /// A transaction writes into a large value, or makes one.
        case write

        /// A transaction cuts a large value off.
        case truncate

        /// A transaction gives what one name stands for to another.
        case rename

        /// A transaction removes a name, or half of them.
        case remove

        /// A transaction goes back to an older revision.
        case restore

        /// A transaction is committed, and its session reads the new revision.
        case commit

        /// Room is made, by a few steps.
        case reclaim

        /// The store is read and checked, by a few steps.
        case scrub

        /// The same state is published again.
        case publish

        /// Every session ends, room is made to the end, and everything is checked.
        case settle

        /// The power goes while the step before is done, and comes back.
        case losePower

        /// The disk refuses one request of the next step.
        case refuse

        /// One copy of something goes bad.
        case damage

        /// On a copy of the disk, all copies of something are destroyed.
        case destroy

        /// Making room is stopped, wherever it is, and a scrub goes on.
        case stop
    }

    /// How many bits each number takes in ``word``.
    private static let sessionShift: UInt64 = 8
    private static let firstShift: UInt64 = 16
    private static let secondShift: UInt64 = 32

    /// What happens.
    public let kind: Kind

    /// Which session does it.
    public let session: UInt8

    /// What it chooses by: a collection or a name, as the kind says.
    public let first: UInt16

    /// What else it chooses by: a revision, a size or a place.
    public let second: UInt32

    /// The step as one number.
    public var word: UInt64 {
        UInt64(kind.rawValue) | UInt64(session) << Self.sessionShift | UInt64(first) << Self.firstShift
            | UInt64(second) << Self.secondShift
    }

    /// The step `kind` of `session`, which chooses by `first` and `second`.
    public init(_ kind: Kind, session: UInt8 = 0, _ first: UInt16 = 0, _ second: UInt32 = 0) {
        self.kind = kind
        self.session = session
        self.first = first
        self.second = second
    }

    /// The step that `word` is; nil when it is none.
    public init?(word: UInt64) {
        guard let kind = Kind(rawValue: UInt8(truncatingIfNeeded: word)) else {
            return nil
        }

        self.init(
            kind, session: UInt8(truncatingIfNeeded: word >> Self.sessionShift),
            UInt16(truncatingIfNeeded: word >> Self.firstShift), UInt32(truncatingIfNeeded: word >> Self.secondShift))
    }
}
