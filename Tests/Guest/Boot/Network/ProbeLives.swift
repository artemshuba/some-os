#if SELFTEST_TCP
    import StreamProbe
    import Support
    import Transport
    import someOS

    /// What each life of the stream probe is started with, and how a life after a fault finds the service:
    /// it listens on the same port, in the life of the service under way.
    ///
    /// Apart from the probe's supervisor, which keeps it, so that the two do not keep each other.
    ///
    /// - Context: Boot thread and the probe's supervising thread, under the kernel lock.
    final class ProbeLives {
        /// How many listeners can wait for the probe: the next life's comes while it may still end the
        /// streams of the last.
        private static let listenerCapacity = 2

        /// How many lives the probe may have: one after each fault it is told to make, and one more.
        private static let lifeLimit = 3

        /// The way to the probe's listeners.
        let link: StreamServerLink

        /// The pages of the probe's streams.
        let pages: PageAccount

        /// The life of the network service under way, which a probe that started again listens to.
        var currentLife: IPv4Life?

        /// Whether another life may follow a fault.
        var mayRestart: Bool { count < Self.lifeLimit }

        private let clock: DomainClock
        private let notes: Sender<ProbeNote>
        private var count = 0

        init(link: StreamServerLink, pages: PageAccount, clock: DomainClock, notes: consuming Sender<ProbeNote>) {
            self.link = link
            self.pages = pages
            self.clock = clock
            self.notes = notes
        }

        /// The grant of the next life, which runs as `domain`.
        func grant(for domain: TypedDomain) -> StreamProbeGrant {
            count += 1

            let listeners = DomainServices.makeChannel(
                of: StreamListener.self, capacity: Self.listenerCapacity, senderHeldBy: .kernel,
                receiverHeldBy: domain.holder)
            link.reconnect(to: listeners.first)
            if count > 1 {
                currentLife?.listen(to: link)
            }

            // The clock travels in a message, which makes it the probe's own.
            let clocks = DomainServices.makeChannel(
                of: MonotonicClock.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: domain.holder)
            guard clocks.first.sendWithoutWaiting(DomainServices.mintClock(over: clock, heldBy: .kernel)) else {
                panic("tcp: clock transfer failed")
            }

            return StreamProbeGrant(
                listeners: listeners.second, clocks: clocks.second,
                allowance: DomainServices.mintAllowance(over: pages, heldBy: domain.holder),
                notes: DomainServices.duplicate(notes, heldBy: domain.holder))
        }
    }
#endif
