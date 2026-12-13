/// A bounded first-in, first-out queue: a channel's messages between their send and their receipt.
///
/// Its storage is made once, at its capacity, so a send into room allocates nothing.
///
/// - Context: Any, one caller at a time.
public struct MessageRing<Message> {
    /// The messages, in a circle: `count` of them from `head` on.
    private var storage: [Message?]

    /// Where the oldest message is.
    private var head = 0

    /// How many messages there are.
    public private(set) var count = 0

    /// How many messages the ring holds at most.
    public var capacity: Int { storage.count }

    /// Whether the ring holds no message.
    public var isEmpty: Bool { count == 0 }

    /// Whether the ring holds all it can.
    public var isFull: Bool { count == storage.count }

    /// An empty ring that holds `capacity` messages.
    ///
    /// - Precondition: `capacity` is at least 1.
    public init(capacity: Int) {
        precondition(capacity >= 1, "a ring holds at least one message")
        storage = Array(repeating: nil, count: capacity)
    }

    /// Adds `message` after the newest; returns false, changing nothing, when the ring is full.
    public mutating func push(_ message: Message) -> Bool {
        guard !isFull else {
            return false
        }

        storage[(head + count) % storage.count] = message
        count += 1
        return true
    }

    /// Takes the oldest message, or nil when there is none.
    public mutating func pop() -> Message? {
        guard let message = storage[head] else {
            return nil
        }

        storage[head] = nil
        head = (head + 1) % storage.count
        count -= 1
        return message
    }
}
