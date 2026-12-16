import _Concurrency

/// Reading and writing the pieces of large values.
extension ObjectSpace where Medium: ~Copyable {
    /// Where a piece's bytes start in its object: it has no links.
    static var chunkOffset: Int { ObjectHeader.byteCount }

    /// The whole blocks of piece `index` of `value`, whose bytes start at ``chunkOffset``.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` when the value's tree has no such piece, or it is another
    ///   object than the value says; and ``StoreFailure/medium``.
    func chunk(_ index: UInt64, of value: LargeValue) async throws(StoreFailure) -> Medium.Buffer {
        guard let row = try await value.chunks.row(index, in: self) else {
            throw .damaged(block: value.chunks.root?.places.primary.block ?? 0)
        }

        let link = row.chunk
        let buffer = try await read(link, into: try medium.makeBuffer(blockCount: link.blockCount)).takeBuffer()
        let expected = Self.chunkHeader(byteCount: LargeValue.byteCount(ofChunk: index, in: value.byteCount))

        guard buffer.withBytes({ try? ObjectHeader(in: $0) }) == expected else {
            throw .damaged(block: link.places.primary.block)
        }

        return buffer
    }

    /// The blocks of a new piece of `byteCount` bytes, with no place yet. It starts with the bytes of `old`, the
    /// whole blocks of the piece it takes the place of, as many as it has room for.
    ///
    /// - Throws: ``StoreFailure/medium`` when there is no memory for it.
    func makeChunk(byteCount: Int, from old: consuming Medium.Buffer?) throws(StoreFailure) -> Medium.Buffer {
        let header = Self.chunkHeader(byteCount: byteCount)
        var buffer = try medium.makeBuffer(blockCount: header.blockCount)
        buffer.withMutableBytes { header.store(into: &$0) }

        if let old = old.take() {
            let end = min(header.objectByteCount, old.blockCount * StoreGeometry.blockByteCount)
            old.copyBytes(Self.chunkOffset..<end, to: Self.chunkOffset, in: &buffer)
        }

        return buffer
    }

    /// Writes the piece of `byteCount` bytes in `buffer`, from ``makeChunk(byteCount:from:)``.
    ///
    /// - Throws: What ``write(_:header:digest:links:leaving:)`` throws.
    mutating func writeChunk(
        _ buffer: consuming Medium.Buffer,
        byteCount: Int,
        leaving reserve: Int
    ) async throws(StoreFailure) -> StoredLink {
        let header = Self.chunkHeader(byteCount: byteCount)
        let digest = buffer.withBytes { SHA256.digest(of: $0.extracting(0..<header.objectByteCount)) }
        return try await write(buffer, header: header, digest: digest, links: [], leaving: reserve).link
    }

    /// The header of a piece of `byteCount` bytes.
    static func chunkHeader(byteCount: Int) -> ObjectHeader {
        guard let header = try? ObjectHeader(schema: LargeValue.chunkSchema, linkCount: 0, payloadByteCount: byteCount)
        else {
            preconditionFailure("a piece of a large value has more bytes than fit an object")
        }

        return header
    }
}
