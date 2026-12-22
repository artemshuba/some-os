import Transport
import someOS

/// What the stream probe is started with.
public struct StreamProbeGrant: ~Copyable, Sendable {
    /// A listener for each life of the network service.
    let listeners: Receiver<StreamListener>

    /// The clock the probe's deadlines are on, which comes once and is the probe's own from then on.
    let clocks: Receiver<MonotonicClock>

    /// The pages the streams read into and write from.
    let allowance: PageAllowance

    /// Where what the probe saw goes.
    let notes: Sender<ProbeNote>

    public init(
        listeners: consuming Receiver<StreamListener>, clocks: consuming Receiver<MonotonicClock>,
        allowance: consuming PageAllowance, notes: consuming Sender<ProbeNote>
    ) {
        self.listeners = listeners
        self.clocks = clocks
        self.allowance = allowance
        self.notes = notes
    }
}
