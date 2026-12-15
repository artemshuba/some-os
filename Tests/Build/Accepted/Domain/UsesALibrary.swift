import StoreFormat
import SwiftOS

/// A domain's own stored type, over a library both it and a service import.
struct Setting: StoredValue {
    static var schema: Schema { Schema(name: "test.setting", version: 1) }

    /// Whether the setting is on.
    let isOn: Bool

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        isOn = try decoder.readBool()
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(isOn)
    }
}
