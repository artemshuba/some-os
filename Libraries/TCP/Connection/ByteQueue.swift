/// Bytes in the order they were added, in memory taken when the queue is made.
struct ByteQueue {
    /// The bytes, going round from the end to the start.
    private var storage: [UInt8]

    /// Where the first byte lies.
    private var start = 0

    /// How many bytes the queue holds.
    private(set) var count = 0

    /// How many more it has room for.
    var freeCount: Int { storage.count - count }

    /// An empty queue with room for `capacity` bytes.
    init(capacity: Int) {
        storage = [UInt8](repeating: 0, count: capacity)
    }

    /// Adds the first bytes of `bytes`, as many as there is room for. Returns how many.
    mutating func append(_ bytes: Span<UInt8>) -> Int {
        let added = min(bytes.count, freeCount)
        place(bytes.extracting(0..<added), at: 0)
        extend(by: added)

        return added
    }

    /// Puts `bytes` into the free room, `offset` bytes after the queue's last. They are not the queue's
    /// until ``extend(by:)`` reaches them.
    ///
    /// - Precondition: they fit there.
    mutating func place(_ bytes: Span<UInt8>, at offset: Int) {
        precondition(offset >= 0 && offset + bytes.count <= freeCount, "bytes are placed only where there is room")

        for index in bytes.indices {
            storage[position(of: count + offset + index)] = bytes[index]
        }
    }

    /// Makes the next `byteCount` bytes of the free room the queue's last.
    ///
    /// - Precondition: they have been placed.
    mutating func extend(by byteCount: Int) {
        precondition(byteCount >= 0 && byteCount <= freeCount, "a queue does not outgrow its room")

        count += byteCount
    }

    /// Copies `byteCount` bytes, from the one at `offset` on, to `outputOffset` in `output`.
    ///
    /// - Precondition: the queue holds them, and the copy lies inside `output`.
    func copy(from offset: Int, count byteCount: Int, into output: inout MutableSpan<UInt8>, at outputOffset: Int) {
        precondition(offset >= 0 && byteCount >= 0 && offset + byteCount <= count, "only held bytes are copied")

        for index in 0..<byteCount {
            output[outputOffset + index] = storage[position(of: offset + index)]
        }
    }

    /// Drops the first `byteCount` bytes.
    ///
    /// - Precondition: the queue holds as many.
    mutating func removeFirst(_ byteCount: Int) {
        precondition(byteCount >= 0 && byteCount <= count, "only held bytes are dropped")

        start = position(of: byteCount)
        count -= byteCount
    }

    /// Drops every byte.
    mutating func removeAll() {
        count = 0
    }

    /// Where the byte at `offset` from the first lies. `offset` is at most the capacity.
    private func position(of offset: Int) -> Int {
        let position = start + offset
        return position < storage.count ? position : position - storage.count
    }
}
