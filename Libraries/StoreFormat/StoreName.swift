/// A name in a store: of an entry, a collection or a schema. From 1 to ``maximumByteCount`` bytes of
/// UTF-8, none of them zero.
///
/// Plain data of one size, so that it travels inside a message. Names are in the order of their
/// bytes.
public struct StoreName: BitwiseCopyable, Comparable, ExpressibleByStringLiteral, Hashable, Sendable {
    /// The bytes a name takes in the format, zeros after its text. Part of the store's format on the
    /// disk: never change it.
    public static let byteCount = 32

    /// The longest text of a name, in bytes: at least one zero follows it.
    public static let maximumByteCount = 31

    /// The bytes of one of its four words.
    private static let wordByteCount = 8

    /// The name's bytes 0 to 7, the first the most significant, so that the words compare as the
    /// bytes do.
    private let first: UInt64

    /// Its bytes 8 to 15.
    private let second: UInt64

    /// Its bytes 16 to 23.
    private let third: UInt64

    /// Its bytes 24 to 31.
    private let fourth: UInt64

    /// The name's text.
    public var text: String {
        var bytes: [UInt8] = []

        for word in [first, second, third, fourth] {
            for index in (0..<Self.wordByteCount).reversed() {
                bytes.append(UInt8(truncatingIfNeeded: word >> (index * UInt8.bitWidth)))
            }
        }

        bytes.removeAll { $0 == 0 }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Whether the name starts with `store.`: the store's own, which no client gives a type.
    public var belongsToTheStore: Bool { text.utf8.starts(with: "store.".utf8) }

    /// The name that says `text`; nil when it is empty, too long or holds a zero.
    public init?(_ text: String) {
        var bytes = InlineArray<32, UInt8>(repeating: 0)
        var count = 0

        for byte in text.utf8 {
            guard byte != 0, count < Self.maximumByteCount else {
                return nil
            }

            bytes[count] = byte
            count += 1
        }

        guard count > 0 else {
            return nil
        }

        self.init(words: bytes.span, at: 0)
    }

    /// The name a program writes down: a failed check when it is no name.
    public init(stringLiteral text: String) {
        guard let name = StoreName(text) else {
            preconditionFailure("a name in a store has from 1 to 31 bytes, none of them zero")
        }

        self = name
    }

    /// The name whose bytes lie at `offset` in `bytes`; nil when they are none: no text, text that is
    /// not UTF-8, or bytes after the text that are not zero.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    init?(in bytes: Span<UInt8>, at offset: Int) {
        var text: [UInt8] = []

        for index in offset..<offset + Self.byteCount where bytes[index] != 0 {
            guard text.count == index - offset else {
                return nil
            }

            text.append(bytes[index])
        }

        guard !text.isEmpty, text.count <= Self.maximumByteCount, String(validating: text, as: UTF8.self) != nil else {
            return nil
        }

        self.init(words: bytes, at: offset)
    }

    /// The name of the 32 bytes at `offset` in `bytes`, which the caller checked.
    private init(words bytes: Span<UInt8>, at offset: Int) {
        first = bytes.bigEndian(at: offset)
        second = bytes.bigEndian(at: offset + Self.wordByteCount)
        third = bytes.bigEndian(at: offset + 2 * Self.wordByteCount)
        fourth = bytes.bigEndian(at: offset + 3 * Self.wordByteCount)
    }

    /// Whether `left` comes before `right`.
    public static func < (left: StoreName, right: StoreName) -> Bool {
        (left.first, left.second, left.third, left.fourth) < (right.first, right.second, right.third, right.fourth)
    }

    /// Stores the name's 32 bytes at `offset` in `bytes`.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes from `offset`.
    func store(into bytes: inout MutableSpan<UInt8>, at offset: Int) {
        bytes.storeBigEndian(first, at: offset)
        bytes.storeBigEndian(second, at: offset + Self.wordByteCount)
        bytes.storeBigEndian(third, at: offset + 2 * Self.wordByteCount)
        bytes.storeBigEndian(fourth, at: offset + 3 * Self.wordByteCount)
    }
}
