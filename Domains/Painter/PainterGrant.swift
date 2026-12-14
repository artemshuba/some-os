import Screen
import SwiftOS

/// What the painter is started with: its console, its allowance of pages, and its two channels with
/// the compositor: one to send its surfaces on, drawn, and one to have them back on, shown.
public struct PainterGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// The pages it may take: ``Painter/allowancePages``.
    public let allowance: PageAllowance

    /// Where it sends each surface it drew.
    public let surfaces: Sender<Surface>

    /// Where it has each surface back once the screen showed it.
    public let shown: Receiver<Surface>

    public init(
        console: consuming Console,
        allowance: consuming PageAllowance,
        surfaces: consuming Sender<Surface>,
        shown: consuming Receiver<Surface>
    ) {
        self.console = console
        self.allowance = allowance
        self.surfaces = surfaces
        self.shown = shown
    }
}
