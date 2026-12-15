/// Reading the integers of the store's format, wherever they lie.
extension Span where Element == UInt8 {
    /// Whether every byte is zero.
    var isZero: Bool {
        for index in indices where self[index] != 0 {
            return false
        }

        return true
    }

    /// The integer whose bytes lie at `offset`, the least significant first: every integer of the
    /// format but a digest's and a name's words.
    ///
    /// - Precondition: the integer's bytes lie inside the span.
    func littleEndian<Value: FixedWidthInteger>(at offset: Int, as type: Value.Type = Value.self) -> Value {
        var value: Value = 0

        for index in 0..<Value.bitWidth / UInt8.bitWidth {
            value |= Value(truncatingIfNeeded: self[offset + index]) << (index * UInt8.bitWidth)
        }

        return value
    }

    /// The integer whose bytes lie at `offset`, the most significant first.
    ///
    /// - Precondition: the integer's bytes lie inside the span.
    func bigEndian<Value: FixedWidthInteger>(at offset: Int, as type: Value.Type = Value.self) -> Value {
        littleEndian(at: offset, as: type).byteSwapped
    }
}
