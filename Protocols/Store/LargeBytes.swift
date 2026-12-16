import SwiftOS

/// A run of a large value's bytes, as it was read.
public struct LargeBytes: ~Copyable, Sendable {
    /// How many bytes there are, at the start of ``pages``: fewer than were asked for at the value's end, and
    /// none past it.
    public let byteCount: Int

    /// The pages they are in, of the client's own allowance.
    private let pages: PageBuffer

    /// The first `byteCount` bytes of `pages`.
    init(_ byteCount: Int, in pages: consuming PageBuffer) {
        self.byteCount = byteCount
        self.pages = pages
    }

    /// Calls `body` with the bytes, and returns what it returns.
    public func withBytes<Result: ~Copyable, Failure: Error>(
        _ body: (Span<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        let byteCount = byteCount
        return try pages.withBytes { bytes throws(Failure) in try body(bytes.extracting(0..<byteCount)) }
    }

    /// Takes the pages out, to write from them or to read into others.
    public consuming func takePages() -> PageBuffer {
        pages
    }
}
