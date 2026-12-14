import Block
import SwiftOS

/// What the disk domain is started with: its console, the virtio block device, its allowance of
/// pages, and the channel its clients' requests come on.
public struct DiskGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// The block device's queue and configuration.
    public let device: VirtioDevice

    /// The pages it may take: one for its requests' headers and statuses, and one for its own
    /// check of the device.
    public let allowance: PageAllowance

    /// Its clients' requests. It serves them until the last client lets its sender go.
    public let requests: Receiver<BlockRequest>

    public init(
        console: consuming Console,
        device: consuming VirtioDevice,
        allowance: consuming PageAllowance,
        requests: consuming Receiver<BlockRequest>
    ) {
        self.console = console
        self.device = device
        self.allowance = allowance
        self.requests = requests
    }
}
