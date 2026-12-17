import IPv4
import NetworkLink
import someOS

/// The link grants a single outstanding transmit. Each clock sample is acknowledged
/// after all transmissions for that batch have completed.
public struct ServiceGrant: ~Copyable, Sendable {
    let address: IPv4Address
    let prefixLength: Int
    let gateway: IPv4Address?
    let input: Receiver<LinkFrame>
    let output: Sender<LinkFrame>
    let reports: Receiver<LinkReport>
    let allowance: PageAllowance
    let clock: Receiver<UInt64>
    let progress: Sender<NetworkProgress>

    /// Transfers the two ends facing the link and the clock publisher into the service.
    public init(
        address: IPv4Address, prefixLength: Int, gateway: IPv4Address?,
        input: consuming Receiver<LinkFrame>, output: consuming Sender<LinkFrame>,
        reports: consuming Receiver<LinkReport>, allowance: consuming PageAllowance,
        clock: consuming Receiver<UInt64>, progress: consuming Sender<NetworkProgress>
    ) {
        self.address = address
        self.prefixLength = prefixLength
        self.gateway = gateway
        self.input = input
        self.output = output
        self.reports = reports
        self.allowance = allowance
        self.clock = clock
        self.progress = progress
    }
}
