/// Whole blocks of memory that move between a store and what is under it.
///
/// A buffer has one owner, so nobody can change its bytes between the moment they are hashed and the
/// moment they are written.
public protocol StoreBuffer: ~Copyable, Sendable {
    /// How many blocks the buffer holds, from 1 to ``StoreGeometry/maximumObjectBlockCount``.
    var blockCount: Int { get }

    /// Calls `body` with the buffer's bytes to read, and returns what it returns.
    func withBytes<Result: ~Copyable, Failure: Error>(
        _ body: (Span<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result

    /// Calls `body` with the buffer's bytes to read and write, and returns what it returns.
    mutating func withMutableBytes<Result: ~Copyable, Failure: Error>(
        _ body: (inout MutableSpan<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result
}
