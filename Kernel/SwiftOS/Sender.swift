/// The right to send messages of `Message` on one channel.
///
/// A capability: only the kernel makes one (``makeChannel(of:capacity:)``, ``duplicate()``), and it
/// cannot be copied. It may itself be sent, which moves it to the receiving domain. Dropping it
/// closes it; when the channel's last sender closes, its receiver finds it closed once empty.
public struct Sender<Message: Transferable & ~Copyable>: ~Copyable, Transferable {
    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: SlotName) {
        self.slot = slot
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// A sender carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { sender, visit in visit(sender.slot) }
    }

    /// Moves `message` into the channel, waiting while it is full. The capabilities in it are the
    /// receiver's once received.
    ///
    /// - Throws: ``ChannelError/closed`` when nobody will receive, ``ChannelError/cancelled`` when the
    ///   task was cancelled while it waited; the message is dropped then, and its capabilities close.
    public func send(_ message: consuming Message) async throws(ChannelError) {
        let carried = Self.slots(of: message)
        let box = Self.box(message)

        while true {
            switch KernelLink.services.send(
                box, carrying: carried, on: slot, messageType: MessageBox<Message>.messageType)
            {
            case .sent:
                return

            case .closed:
                throw .closed

            case .full:
                try await ChannelWait.suspend(.send, on: slot)
            }
        }
    }

    /// A second sender on the same channel, the calling domain's.
    ///
    /// - Throws: ``ChannelError/outOfSlots`` when the domain cannot hold another capability,
    ///   ``ChannelError/closed`` when this sender no longer reaches its channel.
    public func duplicate() throws(ChannelError) -> Sender<Message> {
        Sender(slot: try KernelLink.services.duplicate(slot, messageType: MessageBox<Message>.messageType))
    }

    /// Sends `message` without waiting, from kernel code that holds this sender; returns false, and
    /// drops the message, when the channel is full or closed.
    package func sendWithoutWaiting(_ message: consuming Message) -> Bool {
        let carried = Self.slots(of: message)
        let box = Self.box(message)

        switch KernelLink.services.send(box, carrying: carried, on: slot, messageType: MessageBox<Message>.messageType)
        {
        case .sent: return true
        case .full, .closed: return false
        }
    }

    /// `message`, moved into a box in the kernel's heap, by kernel code.
    private static func box(_ message: consuming Message) -> MessageBox<Message> {
        var pending: Message? = consume message
        var box: MessageBox<Message>?
        KernelLink.services.asKernel {
            if let taken = pending.take() {
                box = MessageBox(taken)
            }
        }

        guard let box else {
            preconditionFailure("a message was not boxed")
        }

        return box
    }

    /// The slots of the capabilities in `message`.
    private static func slots(of message: borrowing Message) -> [SlotName] {
        var slots: [SlotName] = []
        Message.transferWitness.visitSlots(message) { slots.append($0) }
        return slots
    }
}
