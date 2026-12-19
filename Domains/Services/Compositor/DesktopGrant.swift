import Screen
import SomeGraphics
import someOS

/// The manager owns the display and window policy. Each input and publication relay has one reader.
public struct DesktopGrant: ~Copyable, Sendable {
    public typealias Sources = Pair<Pair<Receiver<DisplayLink>, Receiver<Bool>>, Receiver<SeatPacket>>
    public typealias Replies = Pair<Receiver<WindowPaint.Reply>, Receiver<WindowPaint.Reply>>
    public typealias Ports = Pair<Sources, Replies>

    let mode: ScreenMode
    let console: Console
    let ports: Receiver<Ports>
    let root: Receiver<Surface>
    let requests: Pair<Sender<WindowPaint>, Sender<WindowPaint>>
    let control: Sender<DesktopControl>
    let deadlines: Sender<UInt64>
    let frequency: UInt64
    let now: @Sendable () -> UInt64
    let testing: Bool

    public init(
        console: consuming Console, mode: ScreenMode, ports: consuming Receiver<Ports>,
        root: consuming Receiver<Surface>,
        requests: consuming Pair<Sender<WindowPaint>, Sender<WindowPaint>>,
        control: consuming Sender<DesktopControl>, deadlines: consuming Sender<UInt64>,
        frequency: UInt64, now: @escaping @Sendable () -> UInt64, testing: Bool
    ) {
        self.mode = mode
        self.console = console
        self.ports = ports
        self.root = root
        self.requests = requests
        self.control = control
        self.deadlines = deadlines
        self.frequency = frequency
        self.now = now
        self.testing = testing
    }
}

/// A client cannot supply its own owner. Closing the grant retires its last accepted surface.
final class WindowRelay: Sendable {
    let owner: LayerID.Owner
    let replies: Receiver<WindowPaint.Reply>
    let events: Sender<LayerSession.Event>

    init(
        _ owner: LayerID.Owner, _ replies: consuming Receiver<WindowPaint.Reply>,
        _ events: borrowing Sender<LayerSession.Event>
    ) throws(ChannelError) {
        self.owner = owner
        self.replies = replies
        self.events = try events.duplicate()
    }

    func listen() async {
        while let reply = try? await replies.receive() {
            let request = LayerRequest(upload: reply.second)
            guard (try? await events.send(Pair(.window(owner, reply.first), consume request))) != nil else { return }
        }
        try? await events.send(Pair(.window(owner, nil), nil))
    }
}
