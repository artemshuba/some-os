#if SELFTEST_DOMAIN_STOPS
    import Support

    /// A sink that keeps only whether a text went by.
    struct SearchedOutput: ByteSink {
        /// The text's bytes; the first occurs nowhere else in it, so a search that fails starts over there.
        private let wanted: [UInt8]

        /// How many of them the last bytes written match.
        private var matchedCount = 0

        /// Whether the text went by.
        private(set) var isFound = false

        /// A sink that looks for `text`.
        init(lookingFor text: String) {
            wanted = Array(text.utf8)
        }

        mutating func write(_ byte: UInt8) {
            if byte != wanted[matchedCount] {
                matchedCount = 0
            }

            guard byte == wanted[matchedCount] else {
                return
            }

            matchedCount += 1

            if matchedCount == wanted.count {
                isFound = true
                matchedCount = 0
            }
        }
    }
#endif
