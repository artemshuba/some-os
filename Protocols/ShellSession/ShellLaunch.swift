import ShellSyntax

/// A request to run commands joined by bars, or a single one: the words of every stage, each ended by a
/// NUL, and how many words each stage has, in a value of fixed size.
///
/// The interpreter packs it and the session reads it back, without seeing the quotes the words came
/// from. The session trusts nothing in it: ``stages`` checks the framing and every limit again.
public struct ShellLaunch: BitwiseCopyable, Sendable {
    /// The packed words, from the start, and zeroes after them.
    ///
    /// The size is ``CommandLimits/packedByteCount``, which a generic argument cannot name.
    private var bytes = InlineArray<96, UInt8>(repeating: 0)

    /// How many words each stage has, the name included, in order. A byte each keeps the request small
    /// enough for its message.
    ///
    /// The size is ``CommandLimits/stageCount``.
    private var wordCounts = InlineArray<4, UInt8>(repeating: 0)

    /// How many bytes of ``bytes`` the words take, their terminators included.
    private var byteCount: UInt8 = 0

    /// How many stages there are.
    private var stageCount: UInt8 = 0

    /// The words of each stage, or nil when the value is not what ``init(_:)`` makes: its counts disagree
    /// with its bytes, or a word breaks a limit.
    public var stages: [CommandWords]? {
        guard byteCount > 0, byteCount <= bytes.count, (1...wordCounts.count).contains(Int(stageCount)),
            let words = words
        else {
            return nil
        }

        var stages: [CommandWords] = []
        var next = 0

        for stage in 0..<Int(stageCount) {
            let count = Int(wordCounts[stage])

            // Compared by what is left, so no count can overflow the sum.
            guard count > 0, count <= words.count - next,
                let command = try? CommandWords(Array(words[next..<next + count]))
            else {
                return nil
            }

            stages.append(command)
            next += count
        }

        return next == words.count ? stages : nil
    }

    /// Every word in order, or nil when the last one has no terminator inside the count.
    private var words: [[UInt8]]? {
        var words: [[UInt8]] = []
        var word: [UInt8] = []

        for index in 0..<Int(byteCount) {
            guard bytes[index] == 0 else {
                word.append(bytes[index])
                continue
            }

            words.append(word)
            word = []
        }

        return word.isEmpty ? words : nil
    }

    /// The request for the commands `stages`. A line's commands always fit: whatever does not, ``stages``
    /// refuses.
    public init(_ stages: [CommandWords]) {
        self.init(uncheckedStages: stages.map { $0.all })
    }

    /// Packs a single command's `words` without checking them, as far as they fit: for a test of the
    /// session's checks. A `wordCount` or `byteCount` given replaces the true one.
    public init(unchecked words: [[UInt8]], wordCount: Int? = nil, byteCount: Int? = nil) {
        self.init(uncheckedStages: [words], wordCounts: wordCount.map { [$0] }, byteCount: byteCount)
    }

    /// Packs the words of `stages` without checking them, as far as they fit: for a test of the session's
    /// checks. `wordCounts` or a `byteCount` given replace the true ones. Stages past the limit lose
    /// their counts, but not their words. A count that does not fit a byte becomes the nearest that
    /// does, which is out of bounds all the same.
    public init(uncheckedStages stages: [[[UInt8]]], wordCounts: [Int]? = nil, byteCount: Int? = nil) {
        var packedCount = 0

        for word in stages.joined() {
            for byte in word + [0] where packedCount < bytes.count {
                bytes[packedCount] = byte
                packedCount += 1
            }
        }

        let counts = wordCounts ?? stages.map { $0.count }

        for (stage, count) in counts.enumerated() where stage < self.wordCounts.count {
            self.wordCounts[stage] = UInt8(clamping: count)
        }

        stageCount = UInt8(clamping: counts.count)
        self.byteCount = UInt8(clamping: byteCount ?? packedCount)
    }
}
