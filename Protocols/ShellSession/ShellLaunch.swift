import ShellSyntax

/// A request to run a command: its name and operands, each ended by a NUL, in a value of fixed size.
///
/// The interpreter packs it and the session reads it back, without seeing the quotes the words came
/// from. The session trusts nothing in it: ``words`` checks the framing and every limit again.
public struct ShellLaunch: BitwiseCopyable, Sendable {
    /// The packed words, from the start, and zeroes after them.
    ///
    /// The size is ``CommandLimits/packedByteCount``, which a generic argument cannot name.
    private var bytes = InlineArray<96, UInt8>(repeating: 0)

    /// How many bytes of ``bytes`` the words take, their terminators included.
    private var byteCount = 0

    /// How many words there are, the name included.
    private var wordCount = 0

    /// The words, or nil when the value is not what ``init(_:)`` makes: its counts disagree with its
    /// bytes, or a word breaks a limit.
    public var words: CommandWords? {
        guard byteCount > 0, byteCount <= bytes.count else {
            return nil
        }

        var words: [[UInt8]] = []
        var word: [UInt8] = []

        for index in 0..<byteCount {
            guard bytes[index] == 0 else {
                word.append(bytes[index])
                continue
            }

            words.append(word)
            word = []
        }

        // A word left over has no terminator inside the count.
        guard word.isEmpty, words.count == wordCount else {
            return nil
        }

        return try? CommandWords(words)
    }

    /// The request for the command `words`, which their limits make fit.
    public init(_ words: CommandWords) {
        self.init(unchecked: words.all)
    }

    /// Packs `words` without checking them, as far as they fit: for a test of the session's checks. A
    /// `wordCount` or `byteCount` given replaces the true one.
    public init(unchecked words: [[UInt8]], wordCount: Int? = nil, byteCount: Int? = nil) {
        for word in words {
            for byte in word + [0] where self.byteCount < bytes.count {
                bytes[self.byteCount] = byte
                self.byteCount += 1
            }
        }

        self.wordCount = wordCount ?? words.count
        self.byteCount = byteCount ?? self.byteCount
    }
}
