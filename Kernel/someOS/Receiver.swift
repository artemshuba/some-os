/// The right to receive the messages of one channel: there is one per channel.
///
/// A capability: only the kernel makes one, and it cannot be copied; it may be sent, which moves
/// it. Dropping it closes it: queued messages are dropped, and senders find the channel closed.
public struct Receiver<Message: Transferable & ~Copyable>: ~Copyable, Transferable {
    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: SlotName) {
        self.slot = slot
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// A receiver carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { receiver, visit in visit(receiver.slot) }
    }

    /// Whether every sender is gone: what is queued is all that will ever come.
    public var isAbandoned: Bool {
        KernelLink.services.isAbandoned(slot)
    }

    /// The oldest message, waiting while there is none. Its capabilities are now the calling
    /// domain's.
    ///
    /// The kernel moves the message out of its box into this task's frame, so the box never reaches
    /// the domain.
    ///
    /// - Throws: ``ChannelError/closed`` when no sender is left and nothing is queued,
    ///   ``ChannelError/cancelled`` when the task was cancelled while it waited.
    public func receive() async throws(ChannelError) -> Message {
        while true {
            var received: Message?

            switch takeQueued(into: &received) {
            case .received:
                guard let message = received.take() else {
                    preconditionFailure("a received message box was empty")
                }

                return message

            case .closed:
                throw .closed

            case .empty:
                try await ChannelWait.suspend(.receive, on: slot)
            }
        }
    }

    /// Takes the oldest queued message with the same ownership transfer as `receive()`.
    /// Returns nil for an empty or closed channel. Use `receive()` to wait for more work.
    public func receiveWithoutWaiting() -> Message? {
        var received: Message?
        _ = takeQueued(into: &received)
        return received.take()
    }

    /// Takes the oldest queued message, if there is one, into `received`.
    private func takeQueued(into received: inout Message?) -> ReceiveResult {
        KernelLink.services.receive(on: slot, messageType: MessageBox<Message>.messageType) { object in
            // Valid because the kernel checked that the channel's boxes are `MessageBox<Message>`: it
            // recorded this type's token when the channel was made, and each send's.
            let box = unsafe unsafeDowncast(object, to: MessageBox<Message>.self)
            received = box.message.take()
        }
    }
}
