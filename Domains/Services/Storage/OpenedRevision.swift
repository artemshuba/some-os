import StoreFormat

/// A revision that a session was opened on, with what keeps it there.
struct OpenedRevision: Sendable {
    /// Its number; 0 for the empty one before the first commit.
    let number: UInt64

    /// Its entries; nil when it has none.
    let entries: StoredLink?

    /// What keeps them. Whoever has it ends it (``SharedStore/end(_:)``).
    let hold: SessionHold
}
