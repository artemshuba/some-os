import someOS

/// Bytes of a stream at the start of a page: what a read gives, and what a write takes.
public struct StreamBytes: ~Copyable, Sendable {
    /// How many bytes there are.
    public let count: Int

    /// The page that holds them.
    var page: PageBuffer

    /// The first `count` bytes of `page`.
    ///
    /// - Precondition: `count` is at least 1, and no more than the page holds.
    public init(_ page: consuming PageBuffer, count: Int) {
        precondition(count > 0 && count <= page.byteCount, "bytes to write fit their page")

        self.count = count
        self.page = page
    }

    /// Calls `body` with the bytes, and returns what it returns.
    public func withBytes<Result: ~Copyable, Failure: Error>(
        _ body: (Span<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        try page.withBytes { bytes throws(Failure) in try body(bytes.extracting(0..<count)) }
    }
}
