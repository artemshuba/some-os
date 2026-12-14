/// A channel's bookkeeping: its queued messages, its senders, its receiver, and the tasks waiting
/// on each side, without the waiting.
///
/// Many senders, one receiver. A send into a full channel and a receive from an empty one are
/// refused, and the caller decides to wait: it registers its task with ``waitToSend(_:)`` or
/// ``waitToReceive(_:)``, and whoever changes the channel so that the task can go on gets back every
/// task waiting on that side, to wake. A woken task tries again, and waits again if another took
/// what it was woken for. Waking all, not one, is what keeps a change from being lost: a woken task
/// may never try again, cancelled or ended with its domain, and the next waiter would then wait for
/// a change that has already come.
///
/// The refusal and the registration are two calls, and the waiting domain's code between them may
/// be preempted while another changes the channel. So a registration finds out for itself whether
/// the task must still wait, and hands it back at once when not: no change is lost between them. The channel is closed for receiving once no sender is left
/// and no message is queued, and closed for sending once the receiver is gone.
///
/// - Context: Thread, one caller at a time. The state allocates, as arrays do.
public struct ChannelState<Message, Waiter> {
    /// The messages sent and not yet received.
    private var ring: MessageRing<Message>

    /// Tasks waiting for room to send, first to wait first.
    private var sendWaiters: [ChannelWaiter<Waiter>] = []

    /// Tasks waiting for a message, first to wait first.
    private var receiveWaiters: [ChannelWaiter<Waiter>] = []

    /// How many senders are open: one when made, then one per duplicate, less one per close.
    public private(set) var senderCount = 1

    /// Whether the receiver is open.
    public private(set) var isReceiverOpen = true

    /// How many messages are queued.
    public var messageCount: Int { ring.count }

    /// How many tasks wait, on both sides.
    public var waiterCount: Int { sendWaiters.count + receiveWaiters.count }

    /// What a send would find now, without a message: whether there is room and a receiver.
    public var sendReadiness: ChannelSendReadiness {
        guard isReceiverOpen else {
            return .closed
        }

        return ring.isFull ? .full : .ready
    }

    /// A channel with one sender and one receiver that queues `capacity` messages.
    ///
    /// - Precondition: `capacity` is at least 1.
    public init(capacity: Int) {
        ring = MessageRing(capacity: capacity)
    }

    // MARK: - Messages

    /// Queues `message` when there is room and the receiver is open, and hands back every receiver
    /// waiting, first to wait first.
    public mutating func send(_ message: Message) -> ChannelSendOutcome<Waiter> {
        guard isReceiverOpen else {
            return .closed
        }

        guard ring.push(message) else {
            return .full
        }

        return .sent(waking: Self.takeAll(&receiveWaiters))
    }

    /// Takes the oldest message, and hands back every sender waiting for room, first to wait first.
    public mutating func receive() -> ChannelReceiveOutcome<Message, Waiter> {
        guard let message = ring.pop() else {
            return senderCount == 0 ? .closed : .empty
        }

        return .received(message, waking: Self.takeAll(&sendWaiters))
    }

    // MARK: - Ends

    /// Counts one more sender, a duplicate.
    public mutating func addSender() {
        senderCount += 1
    }

    /// Counts one sender fewer; when it was the last, hands back every waiting receiver, which will
    /// find the channel closed once it is empty.
    public mutating func removeSender() -> [Waiter] {
        senderCount -= 1

        guard senderCount == 0 else {
            return []
        }

        return Self.takeAll(&receiveWaiters)
    }

    /// Closes the receiver: takes every queued message, which nobody will receive, and hands back
    /// every waiting sender, which will find the channel closed.
    public mutating func closeReceiver() -> (undelivered: [Message], waking: [Waiter]) {
        isReceiverOpen = false
        var undelivered: [Message] = []

        while let message = ring.pop() {
            undelivered.append(message)
        }

        return (undelivered, Self.takeAll(&sendWaiters))
    }

    // MARK: - Waiting

    /// Registers a task waiting for room to send; hands it back to wake now instead, when a send
    /// would no longer be refused as full: there is room, or the receiver is gone.
    public mutating func waitToSend(_ waiter: ChannelWaiter<Waiter>) -> Waiter? {
        guard isReceiverOpen, ring.isFull else {
            return waiter.waiter
        }

        sendWaiters.append(waiter)
        return nil
    }

    /// Registers a task waiting for a message; hands it back to wake now instead, when a receive
    /// would no longer be refused as empty: a message is queued, or no sender is left.
    public mutating func waitToReceive(_ waiter: ChannelWaiter<Waiter>) -> Waiter? {
        guard ring.isEmpty, senderCount > 0 else {
            return waiter.waiter
        }

        receiveWaiters.append(waiter)
        return nil
    }

    /// Takes the waiter with id `id` out of either queue and hands it back, or nil when none has it:
    /// it was woken already.
    public mutating func cancelWait(id: UInt64) -> Waiter? {
        if let index = sendWaiters.firstIndex(where: { $0.id == id }) {
            return sendWaiters.remove(at: index).waiter
        }

        if let index = receiveWaiters.firstIndex(where: { $0.id == id }) {
            return receiveWaiters.remove(at: index).waiter
        }

        return nil
    }

    /// Forgets every waiter of `holder`, without handing it back: the holder has ended, and its
    /// tasks will never run again. Returns how many there were.
    @discardableResult
    public mutating func dropWaiters(heldBy holder: SlotHolder) -> Int {
        let before = waiterCount
        sendWaiters.removeAll { $0.holder == holder }
        receiveWaiters.removeAll { $0.holder == holder }
        return before - waiterCount
    }

    /// Empties `queue` and returns its waiters, first to wait first.
    private static func takeAll(_ queue: inout [ChannelWaiter<Waiter>]) -> [Waiter] {
        defer { queue.removeAll() }
        return queue.map { $0.waiter }
    }
}
