import SwiftOS

/// What a counter is started with: the requests it serves, each a code and the sender to answer
/// on, and the code it fails on.
public struct CounterGrant: ~Copyable, Sendable {
    /// The requests.
    public let requests: Receiver<Pair<Int, Sender<Int>>>

    /// The code whose request fails a run-time check: the kernel's, so the compiler cannot see it.
    public let failingCode: Int

    public init(requests: consuming Receiver<Pair<Int, Sender<Int>>>, failingCode: Int) {
        self.requests = requests
        self.failingCode = failingCode
    }
}
