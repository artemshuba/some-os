import Support
import someOS

/// What typed domains' capabilities do in the kernel: someOS's ``KernelServices``.
///
/// A capability holds a slot name; the slot, in ``DomainRegistry``, holds what the capability
/// reaches and who holds it. Each operation first reads who acts (``TypedDomain/actingHolder``: the
/// domain whose own code called, or the kernel), then runs as kernel code, and finds only that
/// holder's slots.
///
/// A class to be someOS's services; it has no state of its own.
///
/// - Context: Thread.
final class DomainServices: KernelServices, Sendable {
    /// The services every domain's capabilities use.
    static let shared = DomainServices()

    private static let refusedReason: StaticString = "a channel refused a message it had room for"

    private static let notTheKernelsReason: StaticString = "the kernel duplicated a sender it does not hold"

    /// Installs the services in someOS, once, at boot: before the first capability is made, by the
    /// kernel or for a domain. Later calls change nothing.
    ///
    /// - Context: Thread, after the kernel heap has started: the shared instance is allocated.
    static func install() {
        KernelLink.install(shared)
    }

    /// A console capability held by `holder`, whose lines go to `channel`; the kernel mints it as part
    /// of a grant, past the holder's quota.
    static func mintConsole(writingTo channel: ConsoleChannel, heldBy holder: SlotHolder) -> someOS.Console {
        someOS.Console(slot: SlotName(mintForGrant(.console(channel), heldBy: holder)))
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

    /// A second sender on the channel of `sender`, the kernel's, held by `holder`, minted by the kernel as
    /// part of a grant.
    static func duplicate<Message: Transferable & ~Copyable>(
        _ sender: borrowing Sender<Message>, heldBy holder: SlotHolder
    ) -> Sender<Message> {
        let name = sender.slot

        let duplicate = TypedDomain.asKernel {
            guard case .sender(let channel)? = DomainRegistry.content(of: SlotID(name), heldBy: .kernel) else {
                panic(notTheKernelsReason)
            }

            channel.addSender()
            return DomainRegistry.mintForGrant(.sender(channel), heldBy: holder)
        }

        return Sender(slot: SlotName(duplicate))
    }

    /// A slot for a grant, minted as kernel code.
    private static func mintForGrant(_ content: SlotContent, heldBy holder: SlotHolder) -> SlotID {
        TypedDomain.asKernel { DomainRegistry.mintForGrant(content, heldBy: holder) }
    }

    // MARK: - KernelServices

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

    func send(
        carrying slots: [SlotName],
        on sender: SlotName,
        messageType: ObjectIdentifier,
        boxing makeBox: () -> AnyObject
    ) -> SendResult {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .sender(let channel)? = DomainRegistry.content(of: SlotID(sender), heldBy: actor) else {
                return .closed
            }

            channel.requireMessageType(messageType)

            switch channel.sendReadiness {
            case .closed: return .closed
            case .full: return .full
            case .ready: break
            }

            // The channel has room, and nothing changes it before the send below: kernel code is not
            // preempted, and making the box only allocates.
            let carried = slots.map(SlotID.init)

            guard case .sent = channel.send(Envelope(box: makeBox(), slots: carried)) else {
                panic(Self.refusedReason)
            }

            for slot in carried {
                DomainRegistry.move(slot, from: actor, to: .kernel)
            }

            return .sent
        }
    }

    func receive(on receiver: SlotName, messageType: ObjectIdentifier, unboxing unbox: (AnyObject) -> Void)
        -> ReceiveResult
    {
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

                // The message moves into the receiving task's frame; the box goes with the envelope,
                // here, in kernel code.
                unbox(envelope.box)
                return .received

            case .empty:
                return .empty

            case .closed:
                return .closed
            }
        }
    }

    func isAbandoned(_ receiver: SlotName) -> Bool {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .receiver(let channel)? = DomainRegistry.content(of: SlotID(receiver), heldBy: actor) else {
                return true
            }

            return channel.isAbandoned
        }
    }

    func newWaitID() -> UInt64 {
        TypedDomain.asKernel { DomainRegistry.newWaitID() }
    }

    func wait(_ waker: TaskWaker, id: UInt64, _ side: WaitSide, on slot: SlotName, until deadline: WaitDeadline?) {
        let actor = TypedDomain.actingHolder

        TypedDomain.asKernel {
            guard let content = DomainRegistry.content(of: SlotID(slot), heldBy: actor) else {
                // The slot closed under the task: it wakes, tries again, and finds it closed.
                waker.wake()
                return
            }

            if let deadline {
                guard case .clock(let clock)? = DomainRegistry.content(of: SlotID(deadline.clock), heldBy: actor)
                else {
                    // Without its clock the wait might never end: the task wakes, and finds it gone.
                    waker.wake()
                    return
                }

                clock.end(id, on: SlotID(slot), heldBy: actor, at: deadline.moment)
            }

            content.wait(waker, id: id, heldBy: actor, side)
        }
    }

    func cancelWait(id: UInt64, on slot: SlotName) {
        TypedDomain.asKernel {
            // Whoever cancels, the kernel or the waiting task's own domain, the waiter is found by
            // its id on what its slot reaches, for whoever holds that slot.
            DomainRegistry.content(ofAnyHolder: SlotID(slot))?.cancelWait(id: id)
        }
    }

    func close(_ slot: SlotName) {
        let actor = TypedDomain.actingHolder
        TypedDomain.asKernel { DomainRegistry.close(SlotID(slot), heldBy: actor) }
    }
}
