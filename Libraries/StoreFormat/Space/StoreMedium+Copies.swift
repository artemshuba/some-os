import _Concurrency

/// Reading and writing what a store keeps twice.
extension StoreMedium where Self: ~Copyable {
    /// The first of the copies at `blocks` that can be read and that `isWhole` finds whole, one block
    /// each.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` with the first copy's block when neither is whole, and
    ///   ``StoreFailure/medium`` when neither could be read.
    func readCopy(
        at blocks: BlockPair,
        where isWhole: (Span<UInt8>) -> Bool
    ) async throws(StoreFailure) -> Buffer {
        var failure = StoreFailure.medium

        for block in [blocks.primary, blocks.mirror] {
            do throws(StoreFailure) {
                let buffer = try await read(block, into: try makeBuffer(blockCount: 1))

                if buffer.withBytes(isWhole) {
                    return buffer
                }

                failure = .damaged(block: blocks.primary)
            } catch {
                continue
            }
        }

        throw failure
    }

    /// Writes `buffer`, one block, to both of `blocks`.
    ///
    /// - Throws: ``StoreFailure/medium``; either copy may have been written.
    func writeCopies(_ buffer: consuming Buffer, at blocks: BlockPair) async throws(StoreFailure) {
        let written = try await write(buffer, at: blocks.primary)
        _ = try await write(written, at: blocks.mirror)
    }

    /// A buffer of one block that holds `bytes`.
    ///
    /// - Precondition: `bytes` are no more than a block's.
    /// - Throws: ``StoreFailure/medium`` when there is no memory for it.
    func makeBlock(holding bytes: borrowing [UInt8]) throws(StoreFailure) -> Buffer {
        var buffer = try makeBuffer(blockCount: 1)

        buffer.withMutableBytes { span in
            for index in bytes.indices {
                span[index] = bytes[index]
            }
        }

        return buffer
    }
}
