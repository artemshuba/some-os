/// Copying between buffers.
extension StoreBuffer where Self: ~Copyable {
    /// Copies the bytes `range` to `target`, from `offset` on.
    ///
    /// - Precondition: Both hold them.
    borrowing func copyBytes(_ range: Range<Int>, to offset: Int, in target: inout Self) {
        withBytes { source in
            target.withMutableBytes { bytes in
                for index in 0..<range.count {
                    bytes[offset + index] = source[range.lowerBound + index]
                }
            }
        }
    }
}
