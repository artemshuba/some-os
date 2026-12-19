import Screen
import someOS

/// One text stream and one round-trip surface. Only Display has access to the GPU.
public struct TerminalGrant: ~Copyable, Sendable {
    /// Negotiated screen dimensions.
    let mode: ScreenMode

    /// A single surface charged to this terminal.
    let allowance: PageAllowance

    /// Startup result, after reserving the surface and before accepting output.
    let ready: Sender<Bool>

    /// Number of completed input batches in each returned frame.
    let presented: Sender<Int>

    /// Output from the boot session.
    public let input: Receiver<TerminalPacket>

    /// Transfers the surface to the compositor and back.
    let surfaces: Sender<Surface>
    let shown: Receiver<Surface>

    /// Joins one session to its compositor.
    public init(
        mode: ScreenMode, allowance: consuming PageAllowance, ready: consuming Sender<Bool>,
        input: consuming Receiver<TerminalPacket>, presented: consuming Sender<Int>,
        surfaces: consuming Sender<Surface>, shown: consuming Receiver<Surface>
    ) {
        self.mode = mode
        self.allowance = allowance
        self.ready = ready
        self.input = input
        self.presented = presented
        self.surfaces = surfaces
        self.shown = shown
    }
}
