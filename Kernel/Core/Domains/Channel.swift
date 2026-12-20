import Support
import someOS

/// A typed domains' channel, as the kernel holds it: its bookkeeping, its message type, and the
/// waking of its waiting tasks.
///
/// Its slots reach it: one per sender and one for its receiver (``SlotContent``). It lives in the
/// kernel's heap, as do the boxes it queues, so it points into no domain's arena; the waiting tasks'
/// wakers are the exception, and a domain's end drops its own before its arena goes.
///
/// - Context: Thread, as kernel code.
final class Channel {
    private static let mismatchReason: StaticString = "a channel was used with another message type"

    /// The token of the message boxes it queues (someOS's `MessageBox.messageType`).
    private let messageType: ObjectIdentifier

    /// The queue, the ends and the waiters.
    private var state: ChannelState<Envelope, TaskWaker>

    /// A channel of `capacity` messages whose boxes have the token `messageType`, with one sender
    /// and its receiver.
    init(capacity: Int, messageType: ObjectIdentifier) {
        self.messageType = messageType
        state = ChannelState(capacity: capacity)
    }

    /// Panics unless `messageType` is this channel's: a capability of another message type cannot
    /// reach it unless the kernel made one wrong.
    func requireMessageType(_ messageType: ObjectIdentifier) {
        guard messageType == self.messageType else {
            panic(Self.mismatchReason)
        }
    }

    /// What a send would find now: room, a full channel, or no receiver.
    var sendReadiness: ChannelSendReadiness {
        state.sendReadiness
    }

    /// Whether no sender is left.
    var isAbandoned: Bool {
        state.senderCount == 0
    }

    // MARK: - Messages

    /// Queues `envelope`, waking every waiting receiver.
    func send(_ envelope: Envelope) -> SendResult {
        switch state.send(envelope) {
        case .sent(let waking):
            Self.wake(waking)
            return .sent

        case .full:
            return .full

        case .closed:
            return .closed
        }
    }

    /// Takes the oldest envelope, waking every sender that waits for room.
    func receive() -> ChannelReceiveOutcome<Envelope, TaskWaker> {
        let outcome = state.receive()

        if case .received(_, let waking) = outcome {
            Self.wake(waking)
        }

        return outcome
    }

    // MARK: - Ends

    /// Counts a duplicated sender.
    func addSender() {
        state.addSender()
    }

    /// Counts a closed sender; the last one wakes the waiting receivers.
    func removeSender() {
        Self.wake(state.removeSender())
    }

    /// Closes the receiver: wakes the waiting senders, and returns the envelopes nobody will
    /// receive, whose slots the caller closes.
    func closeReceiver() -> [Envelope] {
        let closing = state.closeReceiver()
        Self.wake(closing.waking)
        return closing.undelivered
    }

    // MARK: - Waiting

    /// Registers a task of `holder` waiting on `side`.
    func wait(_ waker: TaskWaker, id: UInt64, heldBy holder: SlotHolder, _ side: WaitSide) {
        let waiter = ChannelWaiter(id: id, holder: holder, waiter: waker)

        let wakeNow: TaskWaker?

        switch side {
        case .send: wakeNow = state.waitToSend(waiter)
        case .receive: wakeNow = state.waitToReceive(waiter)
        // A channel has no interrupt and no moments: the task tries again at once, and finds out.
        case .interrupt, .completion, .deadline: wakeNow = waker
        }

        // The channel changed after the task found it full or empty: it tries again at once.
        wakeNow?.wake()
    }

    /// Wakes the waiting task `id`, taken out of its queue; does nothing when it was woken already.
    func cancelWait(id: UInt64) {
        state.cancelWait(id: id)?.wake()
    }

    /// Forgets the waiting tasks of `holder`, which has ended, without waking them.
    func dropWaiters(heldBy holder: SlotHolder) {
        state.dropWaiters(heldBy: holder)
    }

    /// Wakes `wakers`, first to wait first.
    private static func wake(_ wakers: [TaskWaker]) {
        for waker in wakers {
            waker.wake()
        }
    }
}
