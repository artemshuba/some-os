/// Reads the unaligned integer fields of the firmware and ELF wire formats.
extension RawSpan {
    /// The caller checks the enclosing record's extent before reading any field.
    func littleEndian<T: FixedWidthInteger>(fromByteOffset offset: Int = 0, as type: T.Type) -> T {
        var value: T = 0
        for index in 0..<MemoryLayout<T>.size {
            value |= T(self[offset + index]) << (index * UInt8.bitWidth)
        }

        return value
    }
}
