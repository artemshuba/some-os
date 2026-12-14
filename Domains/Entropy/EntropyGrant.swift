import SwiftOS

/// What the entropy domain is started with: its console, the virtio entropy device, its allowance
/// of pages, and whether it is the life that faults on purpose.
public struct EntropyGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// The entropy device's queue.
    public let device: VirtioDevice

    /// The pages it may take.
    public let allowance: PageAllowance

    /// Whether it gives the device a page and faults on purpose before it takes it back.
    public let faultsOnPurpose: Bool

    public init(
        console: consuming Console,
        device: consuming VirtioDevice,
        allowance: consuming PageAllowance,
        faultsOnPurpose: Bool
    ) {
        self.console = console
        self.device = device
        self.allowance = allowance
        self.faultsOnPurpose = faultsOnPurpose
    }
}
