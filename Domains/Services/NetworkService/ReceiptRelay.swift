import NetworkLink
import someOS

/// Passes the driver's receipts on to the main task, so that it need not wait for one to take a frame.
final class ReceiptRelay: Sendable {
    private let receipts: Receiver<LinkReport>
    private let events: Sender<NetworkEvent>

    init(_ receipts: consuming Receiver<LinkReport>, _ events: borrowing Sender<NetworkEvent>) throws(ChannelError) {
        self.receipts = receipts
        self.events = try events.duplicate()
    }

    /// Runs until the driver or the main task is gone.
    func listen() async {
        while let receipt = try? await receipts.receive() {
            guard (try? await events.send(NetworkEventKind.receipt(receipt).event())) != nil else {
                return
            }
        }

        try? await events.send(NetworkEventKind.closed.event())
    }
}
