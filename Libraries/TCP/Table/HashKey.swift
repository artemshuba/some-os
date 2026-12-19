/// A secret that turns a connection's addresses and ports into a number nobody else can foretell:
/// SipHash-2-4 (Aumasson and Bernstein, "SipHash: a fast short-input PRF", 2012).
///
/// Whoever learns the key can send in the name of any peer, so it comes from a source of true random
/// bytes and leaves the holder in no form.
public struct HashKey: Sendable {
    /// The four words the function works on.
    private struct State {
        var v0: UInt64
        var v1: UInt64
        var v2: UInt64
        var v3: UInt64

        /// One round, `SipRound`.
        mutating func mix() {
            v0 &+= v1
            v1 = rotated(v1, by: 13) ^ v0
            v0 = rotated(v0, by: 32)
            v2 &+= v3
            v3 = rotated(v3, by: 16) ^ v2
            v0 &+= v3
            v3 = rotated(v3, by: 21) ^ v0
            v2 &+= v1
            v1 = rotated(v1, by: 17) ^ v2
            v2 = rotated(v2, by: 32)
        }

        /// Takes one word of the message, in the function's two rounds.
        mutating func absorb(_ word: UInt64) {
            v3 ^= word
            mix()
            mix()
            v0 ^= word
        }

        private func rotated(_ word: UInt64, by count: UInt64) -> UInt64 {
            word << count | word >> (64 - count)
        }
    }

    /// The bytes of a key.
    public static let byteCount = 16

    /// What the state begins with besides the key: "somepseudorandomlygeneratedbytes".
    private static let initial0: UInt64 = 0x736f_6d65_7073_6575
    private static let initial1: UInt64 = 0x646f_7261_6e64_6f6d
    private static let initial2: UInt64 = 0x6c79_6765_6e65_7261
    private static let initial3: UInt64 = 0x7465_6462_7974_6573

    /// The last word of a message of sixteen bytes: its length, in the highest byte.
    private static let finalWord: UInt64 = 0x1000_0000_0000_0000

    /// What marks the end of the message.
    private static let finalMark: UInt64 = 0xff

    private let word0: UInt64
    private let word1: UInt64

    /// The key in `bytes`, or nil when they are not ``byteCount``.
    public init?(_ bytes: Span<UInt8>) {
        guard bytes.count == Self.byteCount else {
            return nil
        }

        word0 = Self.littleEndian(bytes, at: 0)
        word1 = Self.littleEndian(bytes, at: Self.byteCount / 2)
    }

    /// The word whose lowest byte is at `offset`.
    private static func littleEndian(_ bytes: Span<UInt8>, at offset: Int) -> UInt64 {
        var word: UInt64 = 0

        for index in 0..<8 {
            word |= UInt64(bytes[offset + index]) << UInt64(index * 8)
        }

        return word
    }

    /// The number for a message of two words, each with its lowest byte first.
    public func hash(_ first: UInt64, _ second: UInt64) -> UInt64 {
        var state = State(
            v0: word0 ^ Self.initial0, v1: word1 ^ Self.initial1, v2: word0 ^ Self.initial2,
            v3: word1 ^ Self.initial3)

        state.absorb(first)
        state.absorb(second)
        state.absorb(Self.finalWord)
        state.v2 ^= Self.finalMark

        for _ in 0..<4 {
            state.mix()
        }

        return state.v0 ^ state.v1 ^ state.v2 ^ state.v3
    }
}
