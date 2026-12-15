/// Storing the integers of the store's format, wherever they lie.
extension MutableSpan where Element == UInt8 {
    /// Stores `value` at `offset`, the least significant byte first.
    ///
    /// - Precondition: the integer's bytes lie inside the span.
    mutating func storeLittleEndian<Value: FixedWidthInteger>(_ value: Value, at offset: Int) {
        for index in 0..<Value.bitWidth / UInt8.bitWidth {
            self[offset + index] = UInt8(truncatingIfNeeded: value >> (index * UInt8.bitWidth))
        }
    }

    /// Stores `value` at `offset`, the most significant byte first.
    ///
    /// - Precondition: the integer's bytes lie inside the span.
    mutating func storeBigEndian<Value: FixedWidthInteger>(_ value: Value, at offset: Int) {
        storeLittleEndian(value.byteSwapped, at: offset)
    }

    /// Clears the bytes of `range`.
    ///
    /// - Precondition: the range lies inside the span.
    mutating func clear(_ range: Range<Int>) {
        for index in range {
            self[index] = 0
        }
    }
}
