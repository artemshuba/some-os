import Transport
import someOS

/// What the publisher of the site is started with.
public struct SitePublisherGrant: ~Copyable, Sendable {
    /// A listener for each life of the network service.
    let listeners: Receiver<StreamListener>

    /// The clock the publisher's deadlines are on, which comes once and is its own from then on.
    let clocks: Receiver<MonotonicClock>

    /// The pages the streams read into and write from, and the store's bytes are written from.
    let allowance: PageAllowance

    /// The right to change the published site, which comes once.
    let storage: Receiver<PublisherRights>

    public init(
        listeners: consuming Receiver<StreamListener>, clocks: consuming Receiver<MonotonicClock>,
        allowance: consuming PageAllowance, storage: consuming Receiver<PublisherRights>
    ) {
        self.listeners = listeners
        self.clocks = clocks
        self.allowance = allowance
        self.storage = storage
    }
}
