import StoreFormat

/// A ``SimulatedDisk`` as what a store lies on.
struct SimulatedMedium: StoreMedium {
    /// Blocks in an array.
    struct Buffer: ~Copyable, StoreBuffer {
        /// The buffer's bytes.
        var bytes: [UInt8]

        var blockCount: Int { bytes.count / StoreGeometry.blockByteCount }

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

    /// The disk.
    let disk: SimulatedDisk

    var blockCount: Int { disk.blocks.count }

    func makeBuffer(blockCount: Int) throws(StoreFailure) -> Buffer {
        Buffer(bytes: [UInt8](repeating: 0, count: blockCount * StoreGeometry.blockByteCount))
    }

    func read(_ block: Int, into buffer: consuming Buffer) async throws(StoreFailure) -> Buffer {
        Buffer(bytes: try disk.read(block, count: buffer.blockCount))
    }

    func write(_ buffer: consuming Buffer, at block: Int) async throws(StoreFailure) -> Buffer {
        try disk.write(buffer.bytes, at: block)
        return buffer
    }

    func flush() async throws(StoreFailure) {
        try disk.flush()
    }
}
