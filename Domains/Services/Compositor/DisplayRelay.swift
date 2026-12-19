import Screen
import someOS

/// Wake a sleeping compositor even when the display restarts between two client requests.
/// The private queue can also be read directly while retrying an interrupted presentation.
final class DisplayRelay: Sendable {
    private let incoming: Receiver<DisplayLink>
    private let links: Sender<DisplayLink?>
    private let events: Sender<LayerSession.Event>

    init(
        _ incoming: consuming Receiver<DisplayLink>, _ links: consuming Sender<DisplayLink?>,
        _ events: consuming Sender<LayerSession.Event>
    ) {
        self.incoming = incoming
        self.links = links
        self.events = events
    }

    /// Announce lives by sequence number. A final nil ends a pending connection.
    func listen() async {
        var life = 0

        while let link = try? await incoming.receive() {
            life += 1

            do throws(ChannelError) {
                try await links.send(consume link)
                try await events.send(Pair(.display(life), nil))
            } catch {
                return
            }
        }

        try? await links.send(nil)
        try? await events.send(Pair(.display(life + 1), nil))
    }
}
