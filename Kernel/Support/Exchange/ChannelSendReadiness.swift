/// What a send would find, asked before the message is made ready to go.
public enum ChannelSendReadiness: Equatable, Sendable {
    /// There is room, and the receiver is open: a send now is queued.
    case ready

    /// The channel is full: a send now is refused, and may wait for room.
    case full

    /// Nobody will receive: a send now is refused for good.
    case closed
}
