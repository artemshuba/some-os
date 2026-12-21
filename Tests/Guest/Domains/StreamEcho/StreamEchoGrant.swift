import Transport
import someOS

/// What the stream echo is started with: a listener for each life of the network service, and the
/// pages its streams read into.
public struct StreamEchoGrant: ~Copyable, Sendable {
    let listeners: Receiver<StreamListener>
    let allowance: PageAllowance

    /// `allowance` has a page for each stream there can be at once.
    public init(listeners: consuming Receiver<StreamListener>, allowance: consuming PageAllowance) {
        self.listeners = listeners
        self.allowance = allowance
    }
}
