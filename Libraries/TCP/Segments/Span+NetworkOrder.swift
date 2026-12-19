/// Reading the integers of TCP segments, wherever they lie.
extension Span where Element == UInt8 {
    /// The integer whose bytes lie at `offset`, the most significant first (RFC 9293, 3.1).
    ///
    /// - Precondition: the integer's bytes lie inside the span.
    func networkOrder<Value: FixedWidthInteger & UnsignedInteger>(
        at offset: Int, as type: Value.Type = Value.self
    ) -> Value {
        var value: Value = 0

        for index in 0..<Value.bitWidth / UInt8.bitWidth {
            value = value << UInt8.bitWidth | Value(truncatingIfNeeded: self[offset + index])
        }

        return value
    }
}
