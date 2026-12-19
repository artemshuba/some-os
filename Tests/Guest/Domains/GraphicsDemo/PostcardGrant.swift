import Screen
import SomeGraphics
import someOS

/// One session. The back client waits for departure, the front client waits for recovery.
public struct PostcardGrant: ~Copyable, Sendable {
    /// Diagnostic output and image budget.
    public let console: Console
    public let allowance: PageAllowance

    /// The local namespace. The server independently assigns it from the channel.
    public let owner: LayerID.Owner

    /// At most one exchange at a time.
    public let requests: Sender<LayerRequest>
    public let replies: Receiver<LayerRequest.Reply>

    /// Scripted demo barriers. Only the front client needs the capture hold.
    public let ready: Receiver<Bool>
    public let shown: Sender<Bool>?
    public let hold: Receiver<Bool>?

    /// Directed input for the interactive scenario only.
    public let events: Receiver<SceneEvent>?

    /// The motion profile timestamps input at the producer. The static profile omits the clock.
    public let now: (@Sendable () -> UInt64)?

    public init(
        console: consuming Console, allowance: consuming PageAllowance, owner: LayerID.Owner,
        requests: consuming Sender<LayerRequest>, replies: consuming Receiver<LayerRequest.Reply>,
        ready: consuming Receiver<Bool>, shown: consuming Sender<Bool>? = nil, hold: consuming Receiver<Bool>? = nil,
        events: consuming Receiver<SceneEvent>? = nil, now: (@Sendable () -> UInt64)? = nil
    ) {
        self.console = console
        self.allowance = allowance
        self.owner = owner
        self.requests = requests
        self.replies = replies
        self.ready = ready
        self.shown = consume shown
        self.hold = consume hold
        self.events = consume events
        self.now = now
    }
}
