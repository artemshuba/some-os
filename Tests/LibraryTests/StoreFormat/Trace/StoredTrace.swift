import StoreFormat
import StoreTrace

/// A trace as the replayer finds it in a store (`Tests/Guest/Domains/Replayer/StoredTrace.swift`), which must agree.
struct StoredTrace: StoredValue {
    static var schema: Schema { Schema(name: "replayer.trace", version: 1) }

    /// Its steps, each as one number.
    let words: [UInt64]

    /// What the host's decoder says of it: its schema, and the bytes of its count and its steps.
    var described: String { "\(Self.schema.name.text) \(4 + words.count * 8) bytes" }

    /// The trace of `steps`.
    init(_ steps: [TraceStep]) {
        words = steps.map { $0.word }
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        let count: UInt32 = try decoder.readInteger()
        var words: [UInt64] = []

        for _ in 0..<count {
            words.append(try decoder.readInteger())
        }

        self.words = words
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(UInt32(words.count))

        for word in words {
            encoder.write(word)
        }
    }
}
