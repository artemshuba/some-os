import SwiftOS

/// What the checker is started with: its console, an allowance of one page, and the channels the
/// filler's buffer comes and goes back on.
public struct CheckerGrant: ~Copyable, Sendable {
    /// The checker's console.
    public let console: Console

    /// The pages it may take.
    public let allowance: PageAllowance

    /// Where the filler passes it the buffer.
    public let fromFiller: Receiver<PageBuffer>

    /// Where it passes the buffer back.
    public let toFiller: Sender<PageBuffer>

    public init(
        console: consuming Console,
        allowance: consuming PageAllowance,
        fromFiller: consuming Receiver<PageBuffer>,
        toFiller: consuming Sender<PageBuffer>
    ) {
        self.console = console
        self.allowance = allowance
        self.fromFiller = fromFiller
        self.toFiller = toFiller
    }
}
