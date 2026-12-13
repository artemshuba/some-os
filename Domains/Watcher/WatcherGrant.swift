import SwiftOS

/// What a watcher is started with: its console and the receiver of a channel whose only sender
/// another domain holds.
public struct WatcherGrant: ~Copyable, Sendable {
    /// The watcher's console.
    public let console: Console

    /// The channel it waits on.
    public let peer: Receiver<Int>

    public init(console: consuming Console, peer: consuming Receiver<Int>) {
        self.console = console
        self.peer = peer
    }
}
