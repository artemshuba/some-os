import SwiftOS

/// What a client is started with: its console, the sender of the counter's requests, and how many
/// numbers to ask about.
public struct ClientGrant: ~Copyable, Sendable {
    /// The client's console.
    public let console: Console

    /// The counter's requests, each a code and the sender to answer on.
    public let requests: Sender<Pair<Int, Sender<Int>>>

    /// How many numbers it asks about, from 1 on.
    public let count: Int

    public init(console: consuming Console, requests: consuming Sender<Pair<Int, Sender<Int>>>, count: Int) {
        self.console = console
        self.requests = requests
        self.count = count
    }
}
