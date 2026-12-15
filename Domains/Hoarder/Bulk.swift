import StoreFormat

/// A value as large, or with as many links, as it is asked to be.
struct Bulk: StoredValue {
    static var schema: Schema { Schema(name: "hoarder.bulk", version: 1) }

    /// The bytes an object of no links takes before this value's own: the header, and how many bytes
    /// follow.
    private static let overheadByteCount = 68

    /// The bytes it holds.
    private let bytes: [UInt8]

    /// The notes it links to.
    private let links: [ObjectID<Note>]

    /// A value whose object takes `objectByteCount` bytes.
    init(objectByteCount: Int) {
        bytes = [UInt8](repeating: 1, count: objectByteCount - Self.overheadByteCount)
        links = []
    }

    /// A value that links to `note` `linkCount` times.
    init(linkCount: Int, to note: ObjectID<Note>) {
        bytes = []
        links = [ObjectID<Note>](repeating: note, count: linkCount)
    }

    /// The hoarder never reads one.
    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        throw .unsupportedVersion
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(bytes)

        for link in links {
            encoder.write(link)
        }
    }
}
