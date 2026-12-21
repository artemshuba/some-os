import Transport
import someOS

/// Passes the offers of one listener on to the main task, and tells it when the server lets the
/// listener go. Runs until then, or until it is cancelled.
final class OfferRelay: Sendable {
    /// The number of the listener.
    private let serial: UInt32

    private let offers: Receiver<StreamOffer>
    private let sink: EventSink

    init(serial: UInt32, offers: consuming Receiver<StreamOffer>, sink: EventSink) {
        self.serial = serial
        self.offers = offers
        self.sink = sink
    }

    func listen() async {
        while true {
            let offer: StreamOffer

            do throws(ChannelError) {
                offer = try await offers.receive()
            } catch {
                if error == .closed {
                    try? await sink.send(NetworkEventKind.listenerClosed(serial).event())
                }

                return
            }

            guard (try? await sink.send(NetworkEventKind.offer(serial).event(offer: offer))) != nil else {
                return
            }
        }
    }
}
