import SwiftOS

/// What the filler is started with: its console, its allowance of pages, the channels it passes its
/// buffer to the checker and back on, and the one it gives the buffer back to the kernel on.
public struct FillerGrant: ~Copyable, Sendable {
    /// The filler's console.
    public let console: Console

    /// The pages it may take.
    public let allowance: PageAllowance

    /// Where it passes the buffer to the checker.
    public let toChecker: Sender<PageBuffer>

    /// Where the checker passes it back.
    public let fromChecker: Receiver<PageBuffer>

    /// Where it gives the buffer to the kernel once the passes are done.
    public let toKernel: Sender<PageBuffer>

    public init(
        console: consuming Console,
        allowance: consuming PageAllowance,
        toChecker: consuming Sender<PageBuffer>,
        fromChecker: consuming Receiver<PageBuffer>,
        toKernel: consuming Sender<PageBuffer>
    ) {
        self.console = console
        self.allowance = allowance
        self.toChecker = toChecker
        self.fromChecker = fromChecker
        self.toKernel = toKernel
    }
}
