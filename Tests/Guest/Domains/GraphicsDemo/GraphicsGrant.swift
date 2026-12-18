import Screen
import someOS

/// The client's one surface allowance, exchange channels and monotonic counter.
public struct GraphicsGrant: ~Copyable, Sendable {
    /// Diagnostic output for this run.
    public let console: Console

    /// Pays for the single reusable pixel buffer.
    public let allowance: PageAllowance

    /// Completed frames move to the compositor here.
    public let surfaces: Sender<Surface>

    /// Only a returned surface is writable again.
    public let shown: Receiver<Surface>

    /// Reads the platform counter without retaining any kernel objects.
    public let now: @Sendable () -> UInt64

    public init(
        console: consuming Console, allowance: consuming PageAllowance,
        surfaces: consuming Sender<Surface>, shown: consuming Receiver<Surface>,
        now: @escaping @Sendable () -> UInt64
    ) {
        self.console = console
        self.allowance = allowance
        self.surfaces = surfaces
        self.shown = shown
        self.now = now
    }
}
