extension ByteSource {
    /// The unsigned integer stored little-endian in the `MemoryLayout<Value>.size` bytes at
    /// `offset`, read a byte at a time.
    ///
    /// - Important: Traps when the bytes are not all inside `0..<byteCount`; a reader checks its
    ///   offsets first, as ``byte(at:)`` asks.
    public func littleEndian<Value: FixedWidthInteger & UnsignedInteger>(
        _ type: Value.Type, at offset: Int
    ) -> Value {
        var value: Value = 0

        for index in (0..<MemoryLayout<Value>.size).reversed() {
            value = value << 8 | Value(byte(at: offset + index))
        }

        return value
    }
}
