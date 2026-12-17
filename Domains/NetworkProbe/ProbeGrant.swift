import NetworkLink
import someOS

/// The test peer gets the public link and test coordination channels, never the device.
public struct ProbeGrant: ~Copyable, Sendable {
    let output: Sender<LinkFrame>
    let input: Receiver<Receiver<LinkFrame>>
    let reports: Receiver<LinkReport>
    let allowance: PageAllowance
    let retained: Sender<LinkFrame>
    let resume: Receiver<Bool>
    let result: Sender<LinkReport>
    let exchange: Bool

    public init(
        output: consuming Sender<LinkFrame>, input: consuming Receiver<Receiver<LinkFrame>>,
        reports: consuming Receiver<LinkReport>,
        allowance: consuming PageAllowance, retained: consuming Sender<LinkFrame>, resume: consuming Receiver<Bool>,
        result: consuming Sender<LinkReport>, exchange: Bool
    ) {
        self.output = output
        self.input = input
        self.reports = reports
        self.allowance = allowance
        self.retained = retained
        self.resume = resume
        self.result = result
        self.exchange = exchange
    }
}
