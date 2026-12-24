import _Concurrency

/// Values too large for one object, a run of bytes at a time.
extension StoreEngine where Medium: ~Copyable {
    /// The most blocks one piece takes: its own, and the two lists of where they lie when it is in pieces
    /// itself.
    private static var chunkBlockCount: Int { StoreGeometry.maximumObjectBlockCount + 2 }

    // MARK: - Reading

    /// The large value whose object `link` names.
    ///
    /// - Precondition: ``StoredLink/isLargeValue``.
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``, as all that read do.
    public func largeValue(of link: StoredLink) async throws(StoreFailure) -> LargeValue {
        let object = try await space.object(of: link)

        do {
            return try LargeValue(object)
        } catch {
            throw .damaged(block: link.places.primary.block)
        }
    }

    /// Reads the `count` bytes of `value` from `offset` on into the start of `buffer`, and gives it back. Of
    /// fewer, ``LargeValue/readableByteCount(_:at:)`` says how many there are, and the rest of `buffer` stays
    /// as it was.
    ///
    /// - Precondition: `count` is not negative.
    /// - Throws: ``StoreFailure/outOfRange`` when `buffer` does not hold `count` bytes, or they are more than one
    ///   call reads.
    public func read(
        _ value: LargeValue,
        at offset: UInt64,
        count: Int,
        into buffer: consuming Medium.Buffer
    ) async throws(StoreFailure) -> Medium.Buffer {
        try Self.require(count, in: buffer)
        var filled = buffer

        for part in ChunkPart.parts(of: value.readableByteCount(count, at: offset), at: offset) {
            let start = ObjectSpace<Medium>.chunkOffset + part.bytes.lowerBound
            let chunk = try await space.chunk(part.index, of: value)
            chunk.copyBytes(start..<start + part.bytes.count, to: part.start, in: &filled)
        }

        return filled
    }

    // MARK: - Writing

    /// Puts the first `count` bytes of `buffer` into the value of `draft` from `offset` on, over what is there
    /// and past its end, and returns the draft it becomes. Nothing leads to what was written until a commit
    /// does, or a pin.
    ///
    /// - Throws: ``StoreFailure/outOfRange`` when `offset` is past the value's end, or there are more bytes than
    ///   one call writes or a value has; ``StoreFailure/full(needing:)``, ``StoreFailure/medium``,
    ///   ``StoreFailure/ended`` and what reading throws. `draft` then is what it was.
    public mutating func write(
        _ buffer: borrowing Medium.Buffer,
        count: Int,
        at offset: UInt64,
        to draft: LargeDraft
    ) async throws(StoreFailure) -> LargeDraft {
        try Self.require(count, in: buffer)
        let value = draft.value
        let end = offset.addingReportingOverflow(UInt64(count))

        guard offset <= value.byteCount, !end.overflow else {
            throw .outOfRange
        }

        let parts = ChunkPart.parts(of: count, at: offset)

        guard !parts.isEmpty else {
            return draft
        }

        let byteCount = max(value.byteCount, end.partialValue)
        let nodeCount = try await value.chunks.nodeCount(
            toApply: parts.map { .remove($0.index) },
            puttingAtMost: parts.count(where: { $0.index >= value.chunkCount }),
            in: space)
        let reserve = try await prepareToStore(
            blockCount: parts.count * Self.chunkBlockCount + nodeCount * Self.copyCount)
        let freeBefore = freeBlockCount
        var edits: [TreeEdit<ChunkRow>] = []

        for part in parts {
            let oldByteCount = LargeValue.byteCount(ofChunk: part.index, in: value.byteCount)
            let newByteCount = LargeValue.byteCount(ofChunk: part.index, in: byteCount)
            let isReplaced = part.bytes.lowerBound == 0 && part.bytes.upperBound >= oldByteCount

            // The old piece's blocks of memory are gone before the new one's are written.
            var chunk = try space.makeChunk(
                byteCount: newByteCount, from: isReplaced ? nil : try await space.chunk(part.index, of: value))
            buffer.copyBytes(
                part.start..<part.start + part.bytes.count,
                to: ObjectSpace<Medium>.chunkOffset + part.bytes.lowerBound, in: &chunk)

            let link = try await space.writeChunk(chunk, byteCount: newByteCount, leaving: reserve)
            edits.append(.put(ChunkRow(index: part.index, chunk: link)))
        }

        let chunks = try await value.chunks.applying(edits, in: &space)
        return draft.changed(
            to: LargeValue(byteCount: byteCount, chunks: chunks), writing: freeBefore - freeBlockCount,
            forPieces: parts.count)
    }

    /// Leaves the value of `draft` its first `byteCount` bytes alone, and returns the draft it becomes. It
    /// takes as long however many go.
    ///
    /// - Throws: ``StoreFailure/outOfRange`` when the value has fewer, and what
    ///   ``write(_:count:at:to:)`` throws. `draft` then is what it was.
    public mutating func truncate(
        _ draft: LargeDraft,
        to byteCount: UInt64
    ) async throws(StoreFailure) -> LargeDraft {
        let value = draft.value

        guard byteCount <= value.byteCount else {
            throw .outOfRange
        }

        guard byteCount > 0, byteCount < value.byteCount else {
            return byteCount == 0 ? draft.changed(to: .empty, writing: 0, forPieces: 0) : draft
        }

        let last = LargeValue.chunkCount(forByteCount: byteCount) - 1
        let nodeCount = try await value.chunks.nodeCount(toApply: [.remove(last)], puttingAtMost: 0, in: space)
        let reserve = try await prepareToStore(blockCount: Self.chunkBlockCount + nodeCount * Self.copyCount)
        let freeBefore = freeBlockCount
        let lastByteCount = LargeValue.byteCount(ofChunk: last, in: byteCount)

        // The last piece is written again even when all of it stays, which is rare.
        let chunk = try space.makeChunk(byteCount: lastByteCount, from: try await space.chunk(last, of: value))
        let link = try await space.writeChunk(chunk, byteCount: lastByteCount, leaving: reserve)
        let chunks = try await value.chunks.ending(with: ChunkRow(index: last, chunk: link), in: &space)
        return draft.changed(
            to: LargeValue(byteCount: byteCount, chunks: chunks), writing: freeBefore - freeBlockCount, forPieces: 1)
    }

    /// Requires that one call may move `count` bytes, and that `buffer` holds them.
    private static func require(_ count: Int, in buffer: borrowing Medium.Buffer) throws(StoreFailure) {
        guard count >= 0, count <= LargeValue.maximumTransferByteCount,
            count <= buffer.blockCount * StoreGeometry.blockByteCount
        else {
            throw .outOfRange
        }
    }
}
