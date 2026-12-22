/// Splits a command line into the words of its stages.
///
/// A bar outside quotes separates stages, with or without spaces around it. One or more spaces outside
/// quotes separate words. Double quotes keep the spaces and bars between them, and `""` alone is an empty
/// word. Fragments that touch form one word. A backslash, inside quotes or out, stands before a double
/// quote or another backslash and makes it an ordinary character. Nothing else is special, a single
/// quote included, and nothing is expanded.
struct WordSplitter {
    /// The stages finished so far.
    private var stages: [[[UInt8]]] = []

    /// The words of the stage being read, finished so far.
    private var words: [[UInt8]] = []

    /// The word being read; nil between words, which tells an empty word from none.
    private var word: [UInt8]?

    private var isInQuotes = false
    private var isEscaped = false

    /// The words of each stage of `line`, in order: one stage with no words for a line of spaces.
    ///
    /// - Throws: What makes the line unreadable; its earlier words are dropped with it. A stage without
    ///   words next to a bar, and more stages than ``CommandLimits/stageCount``, make it unreadable too.
    static func stages(of line: [UInt8]) throws(SyntaxProblem) -> [[[UInt8]]] {
        var splitter = WordSplitter()

        for byte in line {
            try splitter.receive(byte)
        }

        return try splitter.finish()
    }

    private mutating func receive(_ byte: UInt8) throws(SyntaxProblem) {
        guard CommandLimits.isPrintable(byte) else {
            throw .invalidByte
        }

        let quote = UInt8(ascii: "\"")
        let backslash = UInt8(ascii: "\\")

        if isEscaped {
            guard byte == quote || byte == backslash else {
                throw .unsupportedEscape
            }

            isEscaped = false
            extendWord(with: byte)
            return
        }

        switch byte {
        case backslash:
            isEscaped = true

        case quote:
            // The opening quote already starts a word, so a pair with nothing between is an empty one.
            isInQuotes.toggle()
            word = word ?? []

        case UInt8(ascii: " ") where !isInQuotes:
            endWord()

        case UInt8(ascii: "|") where !isInQuotes:
            endStage()

        default:
            extendWord(with: byte)
        }
    }

    private mutating func finish() throws(SyntaxProblem) -> [[[UInt8]]] {
        guard !isEscaped else {
            throw .danglingEscape
        }

        guard !isInQuotes else {
            throw .unmatchedQuote
        }

        endStage()

        guard stages.count <= CommandLimits.stageCount else {
            throw .tooManyStages
        }

        guard stages.count == 1 || stages.allSatisfy({ !$0.isEmpty }) else {
            throw .missingStage
        }

        return stages
    }

    private mutating func extendWord(with byte: UInt8) {
        var extended = word ?? []
        extended.append(byte)
        word = extended
    }

    private mutating func endWord() {
        guard let word else {
            return
        }

        words.append(word)
        self.word = nil
    }

    private mutating func endStage() {
        endWord()
        stages.append(words)
        words = []
    }
}
