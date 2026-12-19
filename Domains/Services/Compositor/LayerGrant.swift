import Screen
import someOS

/// Trusted introductions. Neither client can submit requests on its peer's channel.
public struct LayerGrant: ~Copyable, Sendable {
    /// The display supervisor and two private sessions, back then front.
    public typealias Ports = Pair<Inputs, Pair<LayerRequest.Endpoint, LayerRequest.Endpoint>>

    /// Independent notifications for a driver restart and a scheduled wake.
    public typealias Inputs = Pair<Pair<Receiver<DisplayLink>, Receiver<Bool>>, Seat?>

    /// One trusted stream in, one private channel per client out.
    public typealias Seat = Pair<Receiver<SeatPacket>, Pair<Sender<SceneEvent>, Sender<SceneEvent>>>

    /// Per-presentation measurements.
    public let console: Console

    /// Pays for two retained copies.
    public let allowance: PageAllowance

    /// The initial transfer lets the compositor distribute receivers to its child tasks.
    public let ports: Receiver<Ports>

    /// Demo barriers for a new display and the departure of the front client.
    public let recovered: Sender<Bool>
    public let departed: Sender<Bool>

    /// One absolute counter deadline at a time.
    public let deadlines: Sender<UInt64>

    /// Counter ticks per second and the current hardware reading.
    public let frequency: UInt64
    public let now: @Sendable () -> UInt64

    public init(
        console: consuming Console, allowance: consuming PageAllowance, ports: consuming Receiver<Ports>,
        recovered: consuming Sender<Bool>, departed: consuming Sender<Bool>,
        deadlines: consuming Sender<UInt64>, frequency: UInt64, now: @escaping @Sendable () -> UInt64
    ) {
        self.console = console
        self.allowance = allowance
        self.ports = ports
        self.recovered = recovered
        self.departed = departed
        self.deadlines = deadlines
        self.frequency = frequency
        self.now = now
    }
}
