/// A value stored whole, as its seed and its size say: the same two say the same bytes.
public struct TraceDocument: Equatable, Sendable {
    /// Another document it links to, which links to none.
    public struct Origin: Equatable, Sendable {
        /// Its seed.
        public let seed: UInt64

        /// How many bytes it has.
        public let byteCount: Int
    }

    /// What its bytes are made from. No two documents that a trace makes have the same.
    public let seed: UInt64

    /// How many bytes it has.
    public let byteCount: Int

    /// The document it links to; nil when there is none.
    public let origin: Origin?

    /// The document of `byteCount` bytes of `seed`, which links to `origin` when that is given.
    init(seed: UInt64, byteCount: Int, origin: Origin?) {
        self.seed = seed
        self.byteCount = byteCount
        self.origin = origin
    }
}
