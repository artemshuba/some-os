import SwiftOS

/// What pong is started with: the channel of ping's requests, and the one ping hands it a console
/// on. It has no console of its own.
public struct PongGrant: ~Copyable, Sendable {
    /// Ping's requests: a number, and the sender to answer it on.
    public let requests: Receiver<Pair<Int, Sender<Int>>>

    /// Where pong gets the console it writes to.
    public let consoles: Receiver<Console>

    public init(requests: consuming Receiver<Pair<Int, Sender<Int>>>, consoles: consuming Receiver<Console>) {
        self.requests = requests
        self.consoles = consoles
    }
}
