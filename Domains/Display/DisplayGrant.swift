import Screen
import someOS

/// What each life of the display domain is started with: its console, the virtio GPU, its allowance
/// of pages, the two channels its frame travels on to the compositor and back, and after which
/// frame, if any, it faults on purpose.
public struct DisplayGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// The GPU's control queue and configuration.
    public let device: VirtioDevice

    /// The pages it may take: ``Display/allowancePages``.
    public let allowance: PageAllowance

    /// Where it hands its frame over to be drawn into.
    public let frames: Sender<AttachedBuffer>

    /// Where the frame comes back, drawn, to be shown.
    public let drawn: Receiver<AttachedBuffer>

    /// After how many frames shown the life faults on purpose, once it handed the last back; nil for
    /// a life that never does.
    public let faultsAfterFrames: Int?

    /// Nil for discovery. A restarted display must use its predecessor's dimensions.
    public let requiredMode: ScreenMode?

    /// One notification after the first successful attachment.
    public let ready: Sender<ScreenMode>?

    public init(
        console: consuming Console,
        device: consuming VirtioDevice,
        allowance: consuming PageAllowance,
        frames: consuming Sender<AttachedBuffer>,
        drawn: consuming Receiver<AttachedBuffer>,
        faultsAfterFrames: Int?,
        requiredMode: ScreenMode? = .demo,
        ready: consuming Sender<ScreenMode>? = nil
    ) {
        self.console = console
        self.device = device
        self.allowance = allowance
        self.frames = frames
        self.drawn = drawn
        self.faultsAfterFrames = faultsAfterFrames
        self.requiredMode = requiredMode
        self.ready = consume ready
    }
}
