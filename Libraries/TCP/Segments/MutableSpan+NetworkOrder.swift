/// Storing the integers of TCP segments, wherever they lie.
extension MutableSpan where Element == UInt8 {
    /// Stores `value` at `offset`, the most significant byte first (RFC 9293, 3.1).
    ///
    /// - Precondition: the integer's bytes lie inside the span.
    mutating func storeNetworkOrder<Value: FixedWidthInteger & UnsignedInteger>(_ value: Value, at offset: Int) {
        let byteCount = Value.bitWidth / UInt8.bitWidth

        for index in 0..<byteCount {
            let shift = (byteCount - 1 - index) * UInt8.bitWidth
            self[offset + index] = UInt8(truncatingIfNeeded: value >> shift)
        }
    }
}
