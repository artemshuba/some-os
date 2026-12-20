/// Numbered slots waiting for their turn, each at most once.
struct SlotQueue {
    /// The slots, going round from the end to the start.
    private var storage: [Int32]

    /// Which slots are waiting.
    private var isWaiting: [Bool]

    /// Where the first slot stands.
    private var start = 0

    private var count = 0

    /// The slot whose turn is next, or nil when none waits.
    var first: Int? { count > 0 ? Int(storage[start]) : nil }

    /// An empty queue for slots below `slotCount`.
    init(slotCount: Int) {
        storage = [Int32](repeating: 0, count: slotCount)
        isWaiting = [Bool](repeating: false, count: slotCount)
    }

    /// Puts `slot` last, unless it waits already.
    mutating func append(_ slot: Int) {
        guard !isWaiting[slot] else {
            return
        }

        isWaiting[slot] = true
        storage[(start + count) % storage.count] = Int32(slot)
        count += 1
    }

    /// Takes the first slot out, or returns nil when none waits.
    mutating func removeFirst() -> Int? {
        guard count > 0 else {
            return nil
        }

        let slot = Int(storage[start])
        isWaiting[slot] = false
        start = (start + 1) % storage.count
        count -= 1

        return slot
    }
}
