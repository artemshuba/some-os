import NetworkLink
import someOS

/// The device moves once from the bootstrap channel into the driver's own actor.
/// The DMA and delivery allowances remain independent for the entire life.
public struct NetworkGrant: ~Copyable, Sendable {
    let device: Receiver<VirtioDevice>
    let dma: PageAllowance
    let delivery: PageAllowance
    let input: Receiver<LinkFrame>
    let output: Sender<LinkFrame>
    let reports: Sender<LinkReport>

    public init(
        device: consuming Receiver<VirtioDevice>, dma: consuming PageAllowance, delivery: consuming PageAllowance,
        input: consuming Receiver<LinkFrame>, output: consuming Sender<LinkFrame>, reports: consuming Sender<LinkReport>
    ) {
        self.device = device
        self.dma = dma
        self.delivery = delivery
        self.input = input
        self.output = output
        self.reports = reports
    }
}
