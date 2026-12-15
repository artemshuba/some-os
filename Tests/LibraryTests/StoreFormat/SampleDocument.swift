import StoreFormat

/// A stored type of the tests: every kind of thing an encoding holds.
struct SampleDocument: Equatable, StoredValue {
    static var schema: Schema { Schema(name: "sample.document", version: 2) }

    /// The document's title.
    var title: String

    /// How often it was changed.
    var changeCount: Int64 = 0

    /// Whether it is finished.
    var isFinished = false

    /// Its bytes.
    var body: [UInt8] = []

    /// Another document it goes on from.
    var origin: ObjectID<SampleDocument>?

    init(title: String, changeCount: Int64 = 0, isFinished: Bool = false, body: [UInt8] = []) {
        self.title = title
        self.changeCount = changeCount
        self.isFinished = isFinished
        self.body = body
    }

    /// Version 1 had the title alone.
    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        guard version == 1 || version == 2 else {
            throw .unsupportedVersion
        }

        title = try decoder.readString()

        guard version == 2 else {
            return
        }

        changeCount = try decoder.readInteger()
        isFinished = try decoder.readBool()
        body = try decoder.readBytes()
        origin = try decoder.readBool() ? try decoder.readLink() : nil
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(title)
        encoder.write(changeCount)
        encoder.write(isFinished)
        encoder.write(body)
        encoder.write(origin != nil)

        if let origin {
            encoder.write(origin)
        }
    }
}
