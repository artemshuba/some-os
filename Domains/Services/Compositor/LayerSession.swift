import Screen
import SomeGraphics
import someOS

/// One child task per grant. A stalled client can block only its own relay. The private
/// reply channel always has room for the sole request this task forwarded.
final class LayerSession: Sendable {
    /// Only a session relay can assign a client identity.
    enum Signal: BitwiseCopyable, Transferable {
        case client(LayerID.Owner)
        case window(LayerID.Owner, WindowPaint?)
        case display(Int)
        case pulse
        case closed
        case input(SeatPacket)
    }

    typealias Event = Pair<Signal, LayerRequest?>

    /// The main task answers exactly once for each forwarded request.
    let answers: Sender<LayerRequest.Reply>

    private let owner: LayerID.Owner
    private let client: LayerRequest.Endpoint
    private let events: Sender<Event>
    private let replies: Receiver<LayerRequest.Reply>

    init(_ owner: LayerID.Owner, _ client: consuming LayerRequest.Endpoint, _ events: borrowing Sender<Event>)
        throws(ChannelError)
    {
        let local = try makeChannel(of: LayerRequest.Reply.self, capacity: 1)
        answers = local.first
        replies = local.second
        self.owner = owner
        self.events = try events.duplicate()
        self.client = client
    }

    /// End of stream also removes this client's graph and pending upload.
    func serve() async {
        while let request = try? await client.first.receive() {
            do throws(ChannelError) {
                try await events.send(Event(.client(owner), consume request))
                let reply = try await replies.receive()
                try await client.second.send(reply)
            } catch {
                break
            }
        }

        try? await events.send(Event(.client(owner), nil))
    }
}
