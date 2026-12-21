import Transport
import someOS

/// Passes the grants for ports on to the main task, as the owner of the service sends them.
final class GrantRelay: Sendable {
    private let grants: Receiver<ListenerGrant>
    private let sink: EventSink

    init(_ grants: consuming Receiver<ListenerGrant>, _ sink: EventSink) {
        self.grants = grants
        self.sink = sink
    }

    /// Runs until the owner sends no more, or the main task is gone.
    func listen() async {
        while let grant = try? await grants.receive() {
            guard (try? await sink.send(NetworkEventKind.listener.event(listener: grant))) != nil else {
                return
            }
        }
    }
}
