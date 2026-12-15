import Block
import SwiftOS

/// What the disk domain is started with: its console, the virtio block device, its allowance of
/// pages, the channel its clients' requests come on, and when it leaves on purpose, if it does.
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

    /// When it leaves on purpose, for a kernel built to test its clients; nil to serve them all.
    public let departure: DiskDeparture?

    public init(
        console: consuming Console,
        device: consuming VirtioDevice,
        allowance: consuming PageAllowance,
        requests: consuming Receiver<BlockRequest>,
        departure: DiskDeparture? = nil
    ) {
        self.console = console
        self.device = device
        self.allowance = allowance
        self.requests = requests
        self.departure = departure
    }
}
