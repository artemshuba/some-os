import Store

/// One session of a trace, as the store gave it.
///
/// A class, as a list of sessions cannot hold what is not copied.
final class ReplayedSession {
    /// The index of its collection.
    var collection = 0

    /// Its transaction, while it has one.
    var transaction: Transaction?

    /// The revision it reads otherwise.
    var snapshot: Snapshot?

    /// What it was told to wait with when it found no room; nil when it found some.
    var ticket: SpaceTicket?
}
