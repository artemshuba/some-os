import StoreFormat

/// What the author writes: a title, which edition it is, and its text, an object of its own.
struct Document: Equatable, StoredValue {
    static var schema: Schema { Schema(name: "author.document", version: 1) }

    /// The title.
    let title: String

    /// Which edition it is, from 1.
    let edition: UInt64

    /// The text. Editions with equal texts share it.
    let text: ObjectID<Passage>

    /// The edition `edition` of the document `title` with the text `text`.
    init(title: String, edition: UInt64, text: ObjectID<Passage>) {
        self.title = title
        self.edition = edition
        self.text = text
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        guard version == Self.schema.version else {
            throw .unsupportedVersion
        }

        title = try decoder.readString()
        edition = try decoder.readInteger()
        text = try decoder.readLink()
    }

    /// Whether both hold the same, their titles byte for byte, as ``Passage`` compares.
    static func == (one: Document, other: Document) -> Bool {
        one.title.utf8.elementsEqual(other.title.utf8) && one.edition == other.edition && one.text == other.text
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(title)
        encoder.write(edition)
        encoder.write(text)
    }
}
