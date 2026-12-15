/// The SHA-256 of an object: the name of one immutable version of something stored.
///
/// A name, never a right: whoever knows a digest, or works one out, has no access by it.
public struct Digest: BitwiseCopyable, Hashable, Sendable {
    /// The bytes of a digest. Part of the store's format on the disk: never change it.
    public static let byteCount = 32

    /// The bytes of one of its four words.
    private static let wordByteCount = 8

    /// 32 bytes of zero, which the format writes where there is no digest. No bytes are known to have it.
    static var zero: Digest { Digest([0, 0, 0, 0, 0, 0, 0, 0]) }

    /// The digest's bytes 0 to 7, the first the most significant.
    private let first: UInt64

    /// Its bytes 8 to 15.
    private let second: UInt64

    /// Its bytes 16 to 23.
    private let third: UInt64

    /// Its bytes 24 to 31.
    private let fourth: UInt64

    /// The digest in hexadecimal, 64 digits, as `shasum` prints it.
    public var hexadecimal: String {
        Self.hexadecimal(first) + Self.hexadecimal(second) + Self.hexadecimal(third) + Self.hexadecimal(fourth)
    }

    /// The digest of a hash that ended with `state`, whose words give their most significant byte
    /// first (FIPS 180-4, 6.2.2).
    init(_ state: InlineArray<8, UInt32>) {
        first = Self.word(state[0], state[1])
        second = Self.word(state[2], state[3])
        third = Self.word(state[4], state[5])
        fourth = Self.word(state[6], state[7])
    }

    /// The digest whose bytes lie at `offset` in `bytes`.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    public init(in bytes: Span<UInt8>, at offset: Int) {
        first = bytes.bigEndian(at: offset)
        second = bytes.bigEndian(at: offset + Self.wordByteCount)
        third = bytes.bigEndian(at: offset + 2 * Self.wordByteCount)
        fourth = bytes.bigEndian(at: offset + 3 * Self.wordByteCount)
    }

    /// Stores the digest's bytes at `offset` in `bytes`.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    public func store(into bytes: inout MutableSpan<UInt8>, at offset: Int) {
        bytes.storeBigEndian(first, at: offset)
        bytes.storeBigEndian(second, at: offset + Self.wordByteCount)
        bytes.storeBigEndian(third, at: offset + 2 * Self.wordByteCount)
        bytes.storeBigEndian(fourth, at: offset + 3 * Self.wordByteCount)
    }

    /// The 64-bit word whose upper half is `upper` and whose lower half is `lower`.
    private static func word(_ upper: UInt32, _ lower: UInt32) -> UInt64 {
        UInt64(upper) << UInt32.bitWidth | UInt64(lower)
    }

    /// `word` in hexadecimal, with its leading zeros.
    private static func hexadecimal(_ word: UInt64) -> String {
        let digits = String(word, radix: 16)
        return String(repeating: "0", count: 2 * wordByteCount - digits.utf8.count) + digits
    }
}
