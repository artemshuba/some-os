import StoreFormat
import StoreTrace

/// A document of a trace as the store keeps it.
struct Record: StoredValue {
    static var schema: Schema { Schema(name: "replayer.record", version: 1) }

    /// What its bytes are made from.
    let seed: UInt64

    /// Its bytes.
    let bytes: [UInt8]

    /// The record it links to; nil when there is none.
    let origin: ObjectID<Record>?

    /// The record that says `document`, which links to `origin`.
    init(_ document: TraceDocument, linkedTo origin: ObjectID<Record>?) {
        var bytes = [UInt8](repeating: 0, count: document.byteCount)
        var span = bytes.mutableSpan
        TraceBytes.fill(&span, count: document.byteCount, seed: document.seed, from: 0)
        seed = document.seed
        self.bytes = bytes
        self.origin = origin
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        seed = try decoder.readInteger()
        bytes = try decoder.readBytes()
        origin = try decoder.readBool() ? try decoder.readLink() : nil
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(seed)
        encoder.write(bytes)
        encoder.write(origin != nil)

        if let origin {
            encoder.write(origin)
        }
    }

    /// Whether the record has the `byteCount` bytes of `seed`.
    func holds(_ byteCount: Int, of seed: UInt64) -> Bool {
        self.seed == seed && bytes.count == byteCount
            && TraceBytes.match(bytes.span, 0..<byteCount, seed: seed, from: 0)
    }
}
