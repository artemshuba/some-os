import _Concurrency

/// The blocks a store lies on: a disk's, or a test's that loses its power.
///
/// An answered write is in the medium's cache. It is durable once a later ``flush()`` is answered; a
/// loss of power before that may keep it, lose it or keep a part of it, whatever became of the others.
public protocol StoreMedium: ~Copyable, Sendable {
    /// The memory the medium reads into and writes from.
    associatedtype Buffer: StoreBuffer & ~Copyable

    /// How many blocks the medium has.
    var blockCount: Int { get }

    /// A buffer of `blockCount` blocks, all zero.
    ///
    /// - Throws: ``StoreFailure/medium`` when there is no memory for it.
    func makeBuffer(blockCount: Int) throws(StoreFailure) -> Buffer

    /// Fills `buffer` from the medium's blocks that start at `block`, and gives it back.
    ///
    /// - Throws: ``StoreFailure/medium`` when the medium did not do it.
    func read(_ block: Int, into buffer: consuming Buffer) async throws(StoreFailure) -> Buffer

    /// Writes `buffer` to the medium's blocks that start at `block`, and gives it back.
    ///
    /// - Throws: ``StoreFailure/medium`` when the medium did not do it, or may not have.
    func write(_ buffer: consuming Buffer, at block: Int) async throws(StoreFailure) -> Buffer

    /// Makes every write answered before it durable.
    ///
    /// - Throws: ``StoreFailure/medium`` when the medium did not do it, or may not have.
    func flush() async throws(StoreFailure)
}
