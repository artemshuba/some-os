import Support
import SwiftOS

/// What typed domains' capabilities do in the kernel: SwiftOS's ``KernelServices``.
///
/// A capability holds a slot name; the slot, in ``DomainRegistry``, holds what the capability
/// reaches and who holds it. Each operation first reads who acts (``TypedDomain/actingHolder``: the
/// domain whose own code called, or the kernel), then runs as kernel code, and finds only that
/// holder's slots.
///
/// A class to be SwiftOS's services; it has no state of its own.
///
/// - Context: Thread.
final class DomainServices: KernelServices, Sendable {
    /// The services every domain's capabilities use.
    static let shared = DomainServices()

    /// Installs the services in SwiftOS, before the first domain starts; later calls change nothing.
    static func install() {
        KernelLink.install(shared)
    }

    /// A console capability held by `holder`, whose lines go to `channel`; the kernel mints it as part
    /// of a grant, past the holder's quota.
    static func mintConsole(writingTo channel: ConsoleChannel, heldBy holder: SlotHolder) -> SwiftOS.Console {
        SwiftOS.Console(slot: SlotName(mintForGrant(.console(channel), heldBy: holder)))
    }

    /// A channel of `capacity` messages of `Message` whose sender `senderHolder` holds and whose
    /// receiver `receiverHolder` holds, minted by the kernel as part of their grants.
    static func makeChannel<Message: Transferable & ~Copyable>(
        of message: Message.Type,
        capacity: Int,
        senderHeldBy senderHolder: SlotHolder,
        receiverHeldBy receiverHolder: SlotHolder
    ) -> Pair<Sender<Message>, Receiver<Message>> {
        let channel = Channel(capacity: capacity, messageType: MessageBox<Message>.messageType)
        let sender = mintForGrant(.sender(channel), heldBy: senderHolder)
        let receiver = mintForGrant(.receiver(channel), heldBy: receiverHolder)
        return Pair(Sender(slot: SlotName(sender)), Receiver(slot: SlotName(receiver)))
    }

    /// A slot for a grant, minted as kernel code.
    private static func mintForGrant(_ content: SlotContent, heldBy holder: SlotHolder) -> SlotID {
        TypedDomain.asKernel { DomainRegistry.mintForGrant(content, heldBy: holder) }
    }

    // MARK: - KernelServices

    func enterKernel() {
        TypedDomain.enterKernel()
    }

    func leaveKernel() {
        TypedDomain.leaveKernel()
    }

    func write(_ line: String, toConsole slot: SlotName) {
        let actor = TypedDomain.actingHolder

        TypedDomain.asKernel {
            #if SELFTEST_DOMAIN_KERNEL_TRAP
                // A failed run-time check in kernel code a domain called, on the domain's thread: the
                // kernel must stop, not only the domain. Every line a domain writes has a character.
                precondition(line.isEmpty, "deliberate trap in kernel code a typed domain called")
            #endif

            guard case .console(let channel)? = DomainRegistry.content(of: SlotID(slot), heldBy: actor) else {
                return
            }

            let bytes = Array(line.utf8) + [ConsoleChannel.lineFeed]
            TypedDomain.write(bytes.span, to: channel)
        }
    }

    func makeChannel(capacity: Int, messageType: ObjectIdentifier) throws(ChannelError) -> (
        sender: SlotName, receiver: SlotName
    ) {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(ChannelError) in
            let channel = Channel(capacity: capacity, messageType: messageType)

            guard let sender = DomainRegistry.mint(.sender(channel), heldBy: actor) else {
                throw .outOfSlots
            }

            guard let receiver = DomainRegistry.mint(.receiver(channel), heldBy: actor) else {
                DomainRegistry.close(sender, heldBy: actor)
                throw .outOfSlots
            }

            return (SlotName(sender), SlotName(receiver))
        }
    }

    func duplicate(_ slot: SlotName, messageType: ObjectIdentifier) throws(ChannelError) -> SlotName {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(ChannelError) in
            guard case .sender(let channel)? = DomainRegistry.content(of: SlotID(slot), heldBy: actor) else {
                throw .closed
            }

            channel.requireMessageType(messageType)

            guard let duplicate = DomainRegistry.mint(.sender(channel), heldBy: actor) else {
                throw .outOfSlots
            }

            channel.addSender()
            return SlotName(duplicate)
        }
    }

    func send(_ box: AnyObject, carrying slots: [SlotName], on sender: SlotName, messageType: ObjectIdentifier)
        -> SendResult
    {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .sender(let channel)? = DomainRegistry.content(of: SlotID(sender), heldBy: actor) else {
                return .closed
            }

            channel.requireMessageType(messageType)
            let carried = slots.map(SlotID.init)
            let result = channel.send(Envelope(box: box, slots: carried))

            if case .sent = result {
                for slot in carried {
                    DomainRegistry.move(slot, from: actor, to: .kernel)
                }
            }

            return result
        }
    }

    func receive(on receiver: SlotName, messageType: ObjectIdentifier) -> ReceiveResult {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .receiver(let channel)? = DomainRegistry.content(of: SlotID(receiver), heldBy: actor) else {
                return .closed
            }

            channel.requireMessageType(messageType)

            switch channel.receive() {
            case .received(let envelope, _):
                for slot in envelope.slots {
                    DomainRegistry.move(slot, from: .kernel, to: actor)
                }

                return .received(envelope.box)

            case .empty:
                return .empty

            case .closed:
                return .closed
            }
        }
    }

    func newWaitID() -> UInt64 {
        TypedDomain.asKernel { DomainRegistry.newWaitID() }
    }

    func wait(_ waker: TaskWaker, id: UInt64, _ side: WaitSide, on slot: SlotName) {
        let actor = TypedDomain.actingHolder

        TypedDomain.asKernel {
            guard let channel = DomainRegistry.content(of: SlotID(slot), heldBy: actor)?.channel else {
                // The slot closed under the task: it wakes, tries again, and finds it closed.
                waker.wake()
                return
            }

            channel.wait(waker, id: id, heldBy: actor, side)
        }
    }

    func cancelWait(id: UInt64, on slot: SlotName) {
        TypedDomain.asKernel {
            // Whoever cancels, the kernel or the waiting task's own domain, the waiter is found by
            // its id on the channel its slot reaches, for whoever holds that slot.
            DomainRegistry.content(ofAnyHolder: SlotID(slot))?.channel?.cancelWait(id: id)
        }
    }

    func close(_ slot: SlotName) {
        let actor = TypedDomain.actingHolder
        TypedDomain.asKernel { DomainRegistry.close(SlotID(slot), heldBy: actor) }
    }
}
