import Screen
import someOS

/// The timer is independent of the two session relays. No timer runs at rest.
final class FrameRelay: Sendable {
    /// Distinct from client indices and negative display generations.
    static let pulse = 3

    private let pulses: Receiver<Bool>
    private let events: Sender<LayerSession.Event>

    init(_ pulses: consuming Receiver<Bool>, _ events: borrowing Sender<LayerSession.Event>) throws(ChannelError) {
        self.pulses = pulses
        self.events = try events.duplicate()
    }

    /// The kernel only sends on request. Closure aborts a pending barrier.
    func listen() async {
        while let _ = try? await pulses.receive() {
            guard (try? await events.send(Pair(Self.pulse, nil))) != nil else { return }
        }

        try? await events.send(Pair(Self.pulse - 1, nil))
    }
}
