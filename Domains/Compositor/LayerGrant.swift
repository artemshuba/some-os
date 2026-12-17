import Screen
import someOS

/// Trusted introductions. Neither client can submit requests on its peer's channel.
public struct LayerGrant: ~Copyable, Sendable {
    /// The display supervisor and two private sessions, back then front.
    public typealias Ports = Pair<Receiver<DisplayLink>, Pair<LayerRequest.Endpoint, LayerRequest.Endpoint>>

    /// Per-presentation measurements.
    public let console: Console

    /// Pays for two retained copies.
    public let allowance: PageAllowance

    /// The initial transfer lets the compositor distribute receivers to its child tasks.
    public let ports: Receiver<Ports>

    /// Demo barriers for a new display and the departure of the front client.
    public let recovered: Sender<Bool>
    public let departed: Sender<Bool>

    public init(
        console: consuming Console, allowance: consuming PageAllowance, ports: consuming Receiver<Ports>,
        recovered: consuming Sender<Bool>, departed: consuming Sender<Bool>
    ) {
        self.console = console
        self.allowance = allowance
        self.ports = ports
        self.recovered = recovered
        self.departed = departed
    }
}
