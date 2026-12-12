extension DeviceTree {
    /// A NUL-terminated string inside the blob: a node's name, a property's name, or a string of a
    /// value.
    ///
    /// Only made for a string whose NUL the reader has found inside its block, so reading it never
    /// runs past the blob.
    public struct Text {
        /// A sink that compares the bytes written to it with the text's, one at a time, instead of
        /// storing them.
        ///
        /// Writing a literal into it walks the literal's bytes with the loop in ``ByteSink``, so the
        /// comparison reads nothing through a pointer of its own.
        private struct Comparison: ByteSink {
            /// The text being compared.
            let text: Text

            /// The offset of the text's byte the next written byte is compared with.
            var cursor: Int

            /// Whether every byte so far matched.
            var matches = true

            init(text: Text) {
                self.text = text
                self.cursor = text.start
            }

            /// Compares one byte of the literal with the next byte of the text. Stops at the text's
            /// NUL, so a longer literal never reads past the string.
            mutating func write(_ byte: UInt8) {
                guard matches else {
                    return
                }

                let textByte = text.tree.source.byte(at: cursor)
                if textByte == 0 || textByte != byte {
                    matches = false
                    return
                }

                cursor += 1
            }
        }

        /// The tree the string is in.
        let tree: DeviceTree

        /// Where the string's first byte is, in bytes from the start of the blob.
        let start: Int

        /// Whether the string is exactly `literal`: the same bytes, and no more.
        public static func == (text: Text, literal: StaticString) -> Bool {
            var comparison = Comparison(text: text)
            comparison.write(literal)

            return comparison.matches && text.tree.source.byte(at: comparison.cursor) == 0
        }

        /// Writes the string's bytes, without its NUL.
        public func write<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
            var cursor = start
            while true {
                let byte = tree.source.byte(at: cursor)
                if byte == 0 {
                    return
                }

                sink.write(byte)
                cursor += 1
            }
        }
    }
}
