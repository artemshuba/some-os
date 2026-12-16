/// A bounded file transfer. A successful short read makes progress, zero means premature EOF.
/// - Context: Early boot. The callback receives a byte offset and the remaining capacity.
enum FileRead {
    /// Reads exactly the advertised length, refusing errors or impossible sizes immediately.
    static func complete(length: UInt, receive: (UInt, UInt) -> UInt?) -> Bool {
        var offset: UInt = 0
        while offset < length {
            let remaining = length - offset
            guard let count = receive(offset, remaining), count > 0, count <= remaining else { return false }

            offset += count
        }

        return true
    }
}
