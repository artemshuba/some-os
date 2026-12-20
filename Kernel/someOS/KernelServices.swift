/// What capabilities ask of the kernel: the one way from this module into the kernel's own.
///
/// The kernel's module sits above this one, so this module cannot name it. The kernel installs an
/// instance in ``KernelLink`` before any domain runs, and every capability's operation goes through
/// it. Each method is a kernel entry: it acts for the domain whose code called it
/// (or for the kernel, from kernel code), and runs as kernel code. The methods are not generic: a
/// message crosses as its box (``MessageBox``) and its type's token.
package protocol KernelServices: AnyObject, Sendable {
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

    /// Queues a message that carries the capabilities of `slots` on the channel of the sender
    /// `sender`, when the channel has room and a receiver: only then does it call `makeBox`, as
    /// kernel code, which moves the message into its box. A refused message stays with the caller,
    /// so no box of the kernel's is ever left in a domain's frame while it waits. When queued, those
    /// slots are the kernel's until the message is received.
    func send(
        carrying slots: [SlotName],
        on sender: SlotName,
        messageType: ObjectIdentifier,
        boxing makeBox: () -> AnyObject
    ) -> SendResult

    /// Takes the oldest message queued on the channel of the receiver `receiver`: calls `unbox` with
    /// its box, as kernel code, to move the message out, and then lets the box go, so the box never
    /// reaches the domain. Its message's slots are then the caller's.
    func receive(on receiver: SlotName, messageType: ObjectIdentifier, unboxing unbox: (AnyObject) -> Void)
        -> ReceiveResult

    /// Whether the channel of the receiver `receiver` has no sender left; true when the caller does not
    /// hold that slot.
    func isAbandoned(_ receiver: SlotName) -> Bool

    /// A new id for a wait, which its cancellation names.
    func newWaitID() -> UInt64

    /// Registers the running task as waiting on `side` of what `slot` names, a channel, an
    /// interrupt line or a clock; `waker` is handed back once, to wake it, unless its domain ends
    /// first. With a `deadline`, its clock takes the wait out of what `slot` names when the moment
    /// comes, as ``cancelWait(id:on:)`` does.
    func wait(_ waker: TaskWaker, id: UInt64, _ side: WaitSide, on slot: SlotName, until deadline: WaitDeadline?)

    /// Takes the wait `id` out of what `slot` names and wakes its task; does nothing when it was
    /// woken already. On the clock of a wait's deadline, it forgets the deadline and wakes nobody.
    func cancelWait(id: UInt64, on slot: SlotName)

    /// The time on the clock of `clock`, the caller's, in nanoseconds since its start; nil when the
    /// caller does not hold that slot.
    func readClock(_ clock: SlotName) -> UInt64?

    /// Enables the interrupt line of `slot`, the caller's, so that its next interrupt is delivered;
    /// returns false when the caller does not hold that slot.
    func armInterrupt(_ slot: SlotName) -> Bool

    /// Takes the interrupt delivered on the line of `slot` since it was last armed, if one was.
    func takeInterrupt(_ slot: SlotName) -> InterruptTake

    /// A new buffer of `pageCount` zeroed pages, at least one, paid from the allowance of
    /// `allowance`, the caller's: its slot, the caller's, where its bytes start and how many.
    func takePages(_ pageCount: Int, from allowance: SlotName) throws(PageError) -> (
        slot: SlotName, base: UInt, byteCount: Int
    )

    /// A new slot over the allowance of `allowance`, the caller's.
    func duplicateAllowance(_ allowance: SlotName) throws(PageError) -> SlotName

    /// The features the virtio device of `device`, the caller's, and the kernel agreed on.
    func features(of device: SlotName) throws(VirtioError) -> UInt64

    /// The configuration field of `wordCount` 32-bit words, 1 or 2, at `offset` bytes into the
    /// configuration of the virtio device of `device`, the caller's, read whole (virtio 1.3, 2.5.1).
    func readConfiguration(of device: SlotName, at offset: Int, wordCount: Int) throws(VirtioError) -> UInt64

    /// Attaches the buffer of `buffer`, the caller's, to the virtio device of `device`, the caller's:
    /// the device may read it until it is reset, and its frames go back only after that.
    func attach(_ buffer: SlotName, to device: SlotName) throws(VirtioError)

    /// Gives the request of `parts`, whose buffers the caller holds, to the virtio device of
    /// `device`, the caller's; returns the request's number. The buffers' slots are the kernel's
    /// from then on, until the device returns them.
    func submit(_ parts: ChainParts, to device: SlotName, on queue: NetworkQueue?) throws(VirtioError) -> UInt64

    /// The negotiated network address, in wire order.
    func networkAddress(of device: SlotName) throws(VirtioError) -> UInt64

    /// Takes the buffers of request `request` back from the virtio device of `device`, the caller's,
    /// if the device has returned them, and writes them to `buffers` in the request's order; when it
    /// has not, arms the device's line, for the caller to wait. `buffers` has a place for each: the
    /// caller's memory, as an array of the kernel's would leak with a domain that ends holding it.
    func collect(_ request: UInt64, from device: SlotName, into buffers: inout MutableSpan<ChainEntry?>)
        -> VirtioCollect

    /// Closes `slot` when the caller holds it: a dropped capability.
    func close(_ slot: SlotName)
}
