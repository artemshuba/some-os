/// Bytes without an end, which differ from those of any other number, and in every piece a store keeps them in.
struct Take: Sendable {
    /// The bytes of a word.
    private static let wordByteCount: UInt64 = 8

    /// What the number of a word is multiplied with, for the words to differ in all of their bytes: 2 to the
    /// 64th over the golden ratio, made odd.
    private static let factor: UInt64 = 0x9E37_79B9_7F4A_7C15

    /// Which take it is.
    let number: UInt64

    /// The take `number`.
    init(_ number: UInt64) {
        self.number = number
    }

    /// The byte at `offset`.
    subscript(offset: UInt64) -> UInt8 {
        let word = (offset / Self.wordByteCount) &* Self.factor &+ number
        return UInt8(truncatingIfNeeded: word >> (offset % Self.wordByteCount * 8))
    }

    /// Puts the `count` bytes from `offset` on at the start of `bytes`.
    func fill(_ bytes: inout MutableSpan<UInt8>, count: Int, from offset: UInt64) {
        for index in 0..<count {
            bytes[index] = self[offset + UInt64(index)]
        }
    }
}
