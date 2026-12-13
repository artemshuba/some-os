import SwiftOS

/// What a spinner is started with: the console it would report on, and where its steps start.
public struct SpinnerGrant: ~Copyable, Sendable {
    /// The console it would say how many steps it took on, if it ever finished.
    public let console: Console

    /// Where its steps start.
    public let seed: UInt64

    public init(console: consuming Console, seed: UInt64) {
        self.console = console
        self.seed = seed
    }
}
