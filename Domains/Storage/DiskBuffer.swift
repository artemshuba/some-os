import StoreFormat
import SwiftOS

/// A page buffer as the store's format sees it: blocks, each a page.
struct DiskBuffer: ~Copyable, StoreBuffer {
    /// The pages.
    private(set) var pages: PageBuffer

    var blockCount: Int { pages.byteCount / StoreGeometry.blockByteCount }

    /// The blocks in `pages`.
    init(_ pages: consuming PageBuffer) {
        self.pages = pages
    }

    func withBytes<Result: ~Copyable, Failure: Error>(
        _ body: (Span<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        try pages.withBytes(body)
    }

    mutating func withMutableBytes<Result: ~Copyable, Failure: Error>(
        _ body: (inout MutableSpan<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        try pages.withMutableBytes(body)
    }

    /// Takes the pages out.
    consuming func takePages() -> PageBuffer {
        pages
    }
}
