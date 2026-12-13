/// What capabilities ask of the kernel: the one way from this module into the kernel's own.
///
/// The kernel's module sits above this one, so this module cannot name it. The kernel installs an
/// instance in ``KernelLink`` before any domain runs, and every capability's operation goes through
/// it. Each method but the depth pair is a kernel entry: it acts for the domain whose code called it
/// (or for the kernel, from kernel code), and runs as kernel code. The methods are not generic: a
/// message crosses as its box (``MessageBox``) and its type's token.
package protocol KernelServices: AnyObject, Sendable {
    /// Raises the running domain's kernel depth, so that what is allocated until
    /// ``leaveKernel()`` comes from the kernel's heap.
    func enterKernel()

    /// Lowers the depth ``enterKernel()`` raised.
    func leaveKernel()

    /// Writes `line` and a line ending to the console channel of `slot`; does nothing when the
    /// caller does not hold that slot.
    func write(_ line: String, toConsole slot: SlotName)

    /// A new channel of `capacity` messages whose boxes have the token `messageType`: its sender's
    /// and its receiver's slots, the caller's.
    func makeChannel(capacity: Int, messageType: ObjectIdentifier) throws(ChannelError) -> (
        sender: SlotName, receiver: SlotName
    )

    /// A new sender slot on the channel of the sender `slot`, the caller's.
    func duplicate(_ slot: SlotName, messageType: ObjectIdentifier) throws(ChannelError) -> SlotName

    /// Queues `box`, whose message carries the capabilities of `slots`, on the channel of the sender
    /// `sender`; when queued, those slots are the kernel's until the message is received.
    func send(_ box: AnyObject, carrying slots: [SlotName], on sender: SlotName, messageType: ObjectIdentifier)
        -> SendResult

    /// The oldest box queued on the channel of the receiver `receiver`; its message's slots are then
    /// the caller's.
    func receive(on receiver: SlotName, messageType: ObjectIdentifier) -> ReceiveResult

    /// A new id for a wait, which its cancellation names.
    func newWaitID() -> UInt64

    /// Registers the running task as waiting on `side` of the channel `slot` names; `waker` is
    /// handed back once, to wake it, unless its domain ends first.
    func wait(_ waker: TaskWaker, id: UInt64, _ side: WaitSide, on slot: SlotName)

    /// Takes the wait `id` out of the channel `slot` names and wakes its task; does nothing when it
    /// was woken already.
    func cancelWait(id: UInt64, on slot: SlotName)

    /// Closes `slot` when the caller holds it: a dropped capability.
    func close(_ slot: SlotName)
}
