import Transport
import someOS

/// What the web server is started with.
public struct StaticSiteGrant: ~Copyable, Sendable {
    /// A listener for each life of the network service.
    let listeners: Receiver<StreamListener>

    /// The clock the server's deadlines are on, which comes once and is the server's own from then on.
    let clocks: Receiver<MonotonicClock>

    /// The pages the streams read into and write from.
    let allowance: PageAllowance

    #if SITE_TEST
        /// Where a request of the test build asks the kernel to break the network driver at its next
        /// transmission. Each request carries where the kernel says that it is armed.
        let linkFaults: Sender<Sender<Bool>>

        public init(
            listeners: consuming Receiver<StreamListener>, clocks: consuming Receiver<MonotonicClock>,
            allowance: consuming PageAllowance, linkFaults: consuming Sender<Sender<Bool>>
        ) {
            self.listeners = listeners
            self.clocks = clocks
            self.allowance = allowance
            self.linkFaults = linkFaults
        }
    #else
        public init(
            listeners: consuming Receiver<StreamListener>, clocks: consuming Receiver<MonotonicClock>,
            allowance: consuming PageAllowance
        ) {
            self.listeners = listeners
            self.clocks = clocks
            self.allowance = allowance
        }
    #endif
}
