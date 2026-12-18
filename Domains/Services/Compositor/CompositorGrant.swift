import Screen
import someOS

/// What the compositor is started with: its console, its channels with the painter, the channel on
/// which the kernel gives it a link to each life of the display, and two channels with the kernel:
/// one to say the last frame is shown, one the kernel closes when it may end.
public struct CompositorGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where the painter's surfaces come, drawn.
    public let surfaces: Receiver<Surface>

    /// Where it gives each surface back, once the screen showed it.
    public let shown: Sender<Surface>

    /// Where the kernel gives it a link to each life of the display.
    public let displays: Receiver<DisplayLink>

    /// Where it says the last frame is on the screen.
    public let lastShown: Sender<Bool>?

    /// What it waits on before it ends, the last frame still shown: the kernel closes it.
    public let hold: Receiver<Bool>?

    public init(
        console: consuming Console,
        surfaces: consuming Receiver<Surface>,
        shown: consuming Sender<Surface>,
        displays: consuming Receiver<DisplayLink>,
        lastShown: consuming Sender<Bool>? = nil,
        hold: consuming Receiver<Bool>? = nil
    ) {
        self.console = console
        self.surfaces = surfaces
        self.shown = shown
        self.displays = displays
        self.lastShown = consume lastShown
        self.hold = consume hold
    }
}
