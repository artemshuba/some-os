import IPv4
import NetworkLink
import someOS

/// What the service is started with: its addresses, the link's ends that face it, the pages for what it
/// sends, a clock, and what its owner learns of it.
public struct ServiceGrant: ~Copyable, Sendable {
    let address: IPv4Address
    let prefixLength: Int
    let gateway: IPv4Address?
    let ports: Receiver<ServicePorts>
    let output: Sender<LinkFrame>
    let allowance: PageAllowance
    let clock: MonotonicClock
    let transport: TransportSettings?
    let progress: Sender<NetworkProgress>

    /// `ports` holds one message. `output` has room for ``NetworkService/transmitCount`` frames and
    /// `allowance` as many pages. `progress` has room for an answer to each question that waits.
    public init(
        address: IPv4Address, prefixLength: Int, gateway: IPv4Address?, ports: consuming Receiver<ServicePorts>,
        output: consuming Sender<LinkFrame>, allowance: consuming PageAllowance, clock: consuming MonotonicClock,
        transport: TransportSettings?, progress: consuming Sender<NetworkProgress>
    ) {
        self.address = address
        self.prefixLength = prefixLength
        self.gateway = gateway
        self.ports = ports
        self.output = output
        self.allowance = allowance
        self.clock = clock
        self.transport = transport
        self.progress = progress
    }
}
