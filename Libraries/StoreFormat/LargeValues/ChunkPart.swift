/// What a run of a large value's bytes has in one of its pieces.
struct ChunkPart: Equatable, Sendable {
    /// Which piece.
    let index: UInt64

    /// Which of its bytes.
    let bytes: Range<Int>

    /// Where the first of them is in the run.
    let start: Int

    /// The parts of the `count` bytes from `offset` on, in order; none when `count` is 0.
    ///
    /// - Precondition: `count` is not negative, and the sum is no more than 64 bits hold.
    static func parts(of count: Int, at offset: UInt64) -> [ChunkPart] {
        let size = LargeValue.chunkByteCount
        var parts: [ChunkPart] = []
        var start = 0

        while start < count {
            let position = offset + UInt64(start)
            let first = Int(position % UInt64(size))
            let length = min(count - start, size - first)
            parts.append(ChunkPart(index: position / UInt64(size), bytes: first..<first + length, start: start))
            start += length
        }

        return parts
    }
}
