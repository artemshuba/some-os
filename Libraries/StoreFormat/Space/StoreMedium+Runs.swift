import _Concurrency

/// Reading and writing what lies in several runs of blocks.
extension StoreMedium where Self: ~Copyable {
    /// Fills `buffer` from the blocks of `runs`, one run after another, and gives it back. Each of several
    /// goes through a buffer of its own.
    ///
    /// - Precondition: `buffer` holds as many blocks as `runs` have.
    /// - Throws: ``StoreFailure/medium``.
    func read(_ runs: [Range<Int>], into buffer: consuming Buffer) async throws(StoreFailure) -> Buffer {
        if runs.count == 1 {
            return try await read(runs[0].lowerBound, into: buffer)
        }

        var whole = buffer
        var offset = 0

        for run in runs {
            let piece = try await read(run.lowerBound, into: try makeBuffer(blockCount: run.count))

            piece.withBytes { source in
                whole.withMutableBytes { target in
                    for index in 0..<source.count {
                        target[offset + index] = source[index]
                    }
                }
            }

            offset += run.count * StoreGeometry.blockByteCount
        }

        return whole
    }

    /// Writes `buffer` to the blocks of `runs`, one run after another, and gives it back. Each of several
    /// goes through a buffer of its own.
    ///
    /// - Precondition: `buffer` holds as many blocks as `runs` have.
    /// - Throws: ``StoreFailure/medium``; some may have been written.
    func write(_ buffer: consuming Buffer, at runs: [Range<Int>]) async throws(StoreFailure) -> Buffer {
        if runs.count == 1 {
            return try await write(buffer, at: runs[0].lowerBound)
        }

        let whole = buffer
        var offset = 0

        for run in runs {
            var piece = try makeBuffer(blockCount: run.count)

            whole.withBytes { source in
                piece.withMutableBytes { target in
                    for index in 0..<target.count {
                        target[index] = source[offset + index]
                    }
                }
            }

            _ = try await write(piece, at: run.lowerBound)
            offset += run.count * StoreGeometry.blockByteCount
        }

        return whole
    }
}
