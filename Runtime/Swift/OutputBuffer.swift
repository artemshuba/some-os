/// 1 KiB that lies in the program's zeroed data from its first instruction on.
///
/// An `InlineArray` would say the same in one line. But Swift 6.4.3 gives every global variable that
/// holds one a lazy initializer, whatever its size and value, so each byte printed would first ask
/// `swift_once`. So does a noncopyable struct with noncopyable storage. A global made of copyable structs
/// of integers needs none. The fields below only take up the room; the bytes are reached through their
/// address. The output is the only owner, and never copies it.
///
/// - Context: The program's one thread.
@safe
struct OutputBuffer {
    /// 64 bytes.
    private struct Line {
        private var word0: UInt64 = 0
        private var word1: UInt64 = 0
        private var word2: UInt64 = 0
        private var word3: UInt64 = 0
        private var word4: UInt64 = 0
        private var word5: UInt64 = 0
        private var word6: UInt64 = 0
        private var word7: UInt64 = 0
    }

    /// 256 bytes.
    private struct Block {
        private var line0 = Line()
        private var line1 = Line()
        private var line2 = Line()
        private var line3 = Line()
    }

    /// The whole buffer.
    private struct Storage {
        private var block0 = Block()
        private var block1 = Block()
        private var block2 = Block()
        private var block3 = Block()
    }

    /// How many bytes it holds: `OUTPUT_BUFFER_SIZE` of them in `output.h`, which the host test holds
    /// this size to.
    static var byteCount: Int { MemoryLayout<Storage>.size }

    private var storage = Storage()

    /// Puts `byte` at `offset`.
    ///
    /// - Precondition: `offset` is in `0..<byteCount`.
    mutating func store(_ byte: UInt8, at offset: Int) {
        precondition(offset >= 0 && offset < Self.byteCount, "a byte outside the output buffer")

        // The pointer is used inside the call, and the offset was checked above.
        withUnsafeMutableBytes(of: &storage) { bytes in
            unsafe bytes[offset] = byte
        }
    }

    /// Hands the `count` bytes from `offset` on to `write`, whose pointer is good only until it returns.
    ///
    /// - Precondition: they lie in the buffer's ``byteCount`` bytes.
    mutating func withBytes(
        from offset: Int, count: Int, _ write: (UnsafePointer<CChar>?, Int) -> Int
    ) -> Int {
        precondition(
            offset >= 0 && offset <= Self.byteCount && count >= 0 && count <= Self.byteCount - offset,
            "more bytes than the output buffer has")

        // `CChar` is a byte, so the bytes can be read as characters.
        return withUnsafeMutableBytes(of: &storage) { bytes in
            let start = unsafe bytes.baseAddress?.assumingMemoryBound(to: CChar.self)
            return unsafe write(start.map { unsafe $0 + offset }, count)
        }
    }
}
