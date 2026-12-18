import Store
import StoreFormat
import StoreTrace

/// A trace as it lies in a store: its steps, each as one number. The library's tests on the host write them
/// (`Tests/LibraryTests/StoreFormat/Trace/StoredTrace.swift`), and must agree.
struct StoredTrace: StoredValue {
    static var schema: Schema { Schema(name: "replayer.trace", version: 1) }

    /// The steps.
    let steps: [TraceStep]

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        let count: UInt32 = try decoder.readInteger()
        var steps: [TraceStep] = []

        for _ in 0..<count {
            guard let step = TraceStep(word: try decoder.readInteger()) else {
                throw .damaged
            }

            steps.append(step)
        }

        self.steps = steps
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(UInt32(steps.count))

        for step in steps {
            encoder.write(step.word)
        }
    }

    /// The key of the trace `number`.
    static func key(_ number: Int) -> Key<StoredTrace> {
        Key(ServedStore.storeName("trace.\(number)"))
    }
}
