/// The most messages a channel queues: what it costs the kernel is bounded.
public let maximumChannelCapacity = 64

/// A new channel that queues up to `capacity` messages of `Message`: its sender, which may be
/// duplicated, and its receiver, both the calling domain's.
///
/// - Throws: ``ChannelError/invalidCapacity`` for a capacity outside 1 to
///   ``maximumChannelCapacity``; ``ChannelError/outOfSlots`` when the domain cannot hold two more
///   capabilities.
public func makeChannel<Message: Transferable & ~Copyable>(
    of message: Message.Type,
    capacity: Int
) throws(ChannelError) -> Pair<Sender<Message>, Receiver<Message>> {
    guard capacity >= 1, capacity <= maximumChannelCapacity else {
        throw .invalidCapacity
    }

    let ends = try KernelLink.services.makeChannel(
        capacity: capacity, messageType: MessageBox<Message>.messageType)
    return Pair(Sender(slot: ends.sender), Receiver(slot: ends.receiver))
}
