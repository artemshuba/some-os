import StoreFormat

/// Blocks in an array, between a store and an image file.
struct FileBuffer: ~Copyable, StoreBuffer {
    /// The buffer's bytes, whole blocks.
    var bytes: [UInt8]

    var blockCount: Int { bytes.count / StoreGeometry.blockByteCount }

    /// `blockCount` blocks of zeros.
    init(blockCount: Int) {
        bytes = [UInt8](repeating: 0, count: blockCount * StoreGeometry.blockByteCount)
    }

    /// As many blocks as `content` takes, with zeros after it.
    init(holding content: ArraySlice<UInt8>) {
        self.init(blockCount: StoreGeometry.blockCount(for: content.count))
        bytes.replaceSubrange(0..<content.count, with: content)
    }

    func withBytes<Result: ~Copyable, Failure: Error>(
        _ body: (Span<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        try body(bytes.span)
    }

    mutating func withMutableBytes<Result: ~Copyable, Failure: Error>(
        _ body: (inout MutableSpan<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        var span = bytes.mutableSpan
        return try body(&span)
    }
}
