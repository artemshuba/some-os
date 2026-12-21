import someOS

/// The sender of events that the relays of listeners and streams share: theirs come and go, and one
/// sender for all of them costs the service one capability.
final class EventSink: Sendable {
    private let events: Sender<NetworkEvent>

    init(_ events: borrowing Sender<NetworkEvent>) throws(ChannelError) {
        self.events = try events.duplicate()
    }

    /// Sends `event` to the main task, waiting while there is no room.
    func send(_ event: consuming NetworkEvent) async throws(ChannelError) {
        try await events.send(event)
    }
}
