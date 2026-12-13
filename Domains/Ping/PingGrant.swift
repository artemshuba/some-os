import SwiftOS

/// What ping is started with: its console, the consoles the kernel gives it to pass on, the channel
/// of pong's requests, and the channel it hands pong a console on.
public struct PingGrant: ~Copyable, Sendable {
    /// Ping's own console.
    public let console: Console

    /// Consoles the kernel sends ping; ping owns what it receives, so it may give it away.
    public let consoles: Receiver<Console>

    /// Pong's requests: a number, and the sender to answer it on.
    public let requests: Sender<Pair<Int, Sender<Int>>>

    /// Where ping hands pong a console.
    public let handoff: Sender<Console>

    public init(
        console: consuming Console,
        consoles: consuming Receiver<Console>,
        requests: consuming Sender<Pair<Int, Sender<Int>>>,
        handoff: consuming Sender<Console>
    ) {
        self.console = console
        self.consoles = consoles
        self.requests = requests
        self.handoff = handoff
    }
}
