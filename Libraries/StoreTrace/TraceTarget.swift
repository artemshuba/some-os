import _Concurrency

/// A store that a trace runs on: the ways a ``TraceRunner`` has to it.
///
/// Sessions, collections and names are numbers, which the target gives names of its own. All but
/// ``reopen()`` throw ``TraceInterruption``, as that says. A session is opened only where none is open.
public protocol TraceTarget: ~Copyable {
    /// Opens `session` on the newest revision of `collection` before `limit`, or on the newest of all when that is nil,
    /// and returns the revision's number; 0 when there is none.
    mutating func open(
        _ session: Int, on collection: Int, before limit: UInt64?
    ) async throws(TraceInterruption) -> UInt64

    /// Begins a transaction on `collection` in `session`, and returns the revision it starts from.
    mutating func begin(_ session: Int, on collection: Int) async throws(TraceInterruption) -> UInt64

    /// Ends `session`, and drops what its transaction changed.
    mutating func close(_ session: Int) async

    /// Whether `name` stands for `value` in `session`, all of it; nil stands for nothing.
    mutating func finds(
        _ value: TraceValue?, as name: Int, in session: Int
    ) async throws(TraceInterruption) -> Bool

    /// Stores `document` as `name`. It links to what `origin` stands for, when that is given.
    mutating func put(
        _ document: TraceDocument, linkedTo origin: Int?, as name: Int, in session: Int
    ) async throws(TraceInterruption)

    /// Puts `count` bytes of `seed` into the large value `name` from `offset` on, or makes it.
    mutating func write(
        _ count: Int, seed: UInt64, at offset: UInt64, to name: Int, in session: Int
    ) async throws(TraceInterruption)

    /// Leaves the large value `name` its first `byteCount` bytes alone.
    mutating func truncate(_ name: Int, to byteCount: UInt64, in session: Int) async throws(TraceInterruption)

    /// Has `other` stand for what `name` does, and `name` for nothing.
    mutating func rename(_ name: Int, to other: Int, in session: Int) async throws(TraceInterruption)

    /// Has `name` stand for nothing.
    mutating func remove(_ name: Int, in session: Int) async throws(TraceInterruption)

    /// Has the transaction go back to the newest revision before `limit`, and returns its number; 0 for the empty
    /// collection.
    mutating func restore(
        before limit: UInt64, in session: Int
    ) async throws(TraceInterruption) -> UInt64

    /// Commits the transaction, whose session then reads the new revision, and returns that one's number.
    mutating func commit(_ session: Int) async throws(TraceInterruption) -> UInt64

    /// Does what is no client's: makes room, scrubs, or has something go wrong, as `step` says. `model` is what the
    /// store should hold. A target that cannot do it does nothing.
    mutating func disturb(_ step: TraceStep, _ model: TraceModel) async throws(TraceInterruption)

    /// Opens the store again after it was lost. No session is open then.
    mutating func reopen() async throws(TraceInterruption)
}
