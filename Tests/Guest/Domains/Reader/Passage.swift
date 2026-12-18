import StoreFormat

/// A text, as the author stores it. See ``Document`` on why the reader has its own.
struct Passage: Equatable, StoredValue {
    static var schema: Schema { Schema(name: "author.passage", version: 1) }

    /// The text.
    let text: String

    /// The passage that says `text`.
    init(_ text: String) {
        self.text = text
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        guard version == Self.schema.version else {
            throw .unsupportedVersion
        }

        text = try decoder.readString()
    }

    /// Whether both say the same bytes. Comparing the strings themselves would compare them as Unicode,
    /// whose tables the kernel's image does not hold.
    static func == (one: Passage, other: Passage) -> Bool {
        one.text.utf8.elementsEqual(other.text.utf8)
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(text)
    }
}
