import SwiftOS

/// What the display domain is started with: its console, the virtio GPU, its allowance of pages,
/// and two channels with the kernel: one to say its frame is shown, one the kernel closes when the
/// frame may go.
public struct DisplayGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// The GPU's control queue and configuration.
    public let device: VirtioDevice

    /// The pages it may take: ``Display/allowancePages``.
    public let allowance: PageAllowance

    /// Where it says its frame is on the screen.
    public let shown: Sender<Bool>

    /// What it waits on before it ends, its frame still shown: the kernel closes it.
    public let hold: Receiver<Bool>

    public init(
        console: consuming Console,
        device: consuming VirtioDevice,
        allowance: consuming PageAllowance,
        shown: consuming Sender<Bool>,
        hold: consuming Receiver<Bool>
    ) {
        self.console = console
        self.device = device
        self.allowance = allowance
        self.shown = shown
        self.hold = hold
    }
}
