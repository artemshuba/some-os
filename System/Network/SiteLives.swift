#if EFI_KERNEL
    import StaticSite
    import Support
    #if SITE_TEST
        import Synchronization
    #endif
    import Transport
    import someOS

    /// What each life of the web server is started with, and how a life after a fault finds the network
    /// service: it listens on the same port, in the life of the service under way.
    ///
    /// Apart from the server's supervisor, which keeps it, so that the two do not keep each other.
    ///
    /// - Context: Boot thread and the server's supervising thread, under the kernel lock.
    final class SiteLives {
        /// The port the site is served on.
        static let port: UInt16 = 8080

        /// How many listeners can wait for the server: the next life's comes while it may still end the
        /// streams of the last.
        private static let listenerCapacity = 2

        /// How many requests of the test build to break the driver can wait for the kernel.
        private static let linkFaultCapacity = 1

        /// The way to the server's listeners.
        let link: StreamServerLink

        /// The pages of the server's streams.
        let pages: PageAccount

        /// The life of the network service under way, which a server that started again listens to.
        var currentLife: IPv4Life?

        #if SITE_TEST
            /// Where the test build's requests to break the driver arrive, each with where to say that the
            /// fault is armed.
            let linkFaults: Receiver<Sender<Bool>>

            /// Whether the thread that breaks the driver is to end.
            let breakingEnds = Atomic<Bool>(false)

            private let linkFaultSender: Sender<Sender<Bool>>
        #endif

        private let clock: DomainClock
        private var count = 0

        /// The lives of a server whose deadlines are on `clock`, with `connectionLimit` connections at once.
        init(clock: DomainClock, connectionLimit: Int) {
            link = StreamServerLink(port: Self.port, connectionLimit: connectionLimit)

            // A page for each stream's read and one for its write, for this life of the service and the
            // last, which may still be ending.
            pages = PageAccount(pageLimit: 4 * connectionLimit)
            self.clock = clock

            #if SITE_TEST
                let faults = DomainServices.makeChannel(
                    of: Sender<Bool>.self, capacity: Self.linkFaultCapacity, senderHeldBy: .kernel,
                    receiverHeldBy: .kernel)
                linkFaults = consume faults.second
                linkFaultSender = consume faults.first
            #endif
        }

        /// The grant of the next life, which runs as `domain`.
        func grant(for domain: TypedDomain) -> StaticSiteGrant {
            count += 1

            let listeners = DomainServices.makeChannel(
                of: StreamListener.self, capacity: Self.listenerCapacity, senderHeldBy: .kernel,
                receiverHeldBy: domain.holder)
            link.reconnect(to: listeners.first)
            if count > 1 {
                currentLife?.listen(to: link)
            }

            // The clock travels in a message, which makes it the server's own.
            let clocks = DomainServices.makeChannel(
                of: MonotonicClock.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: domain.holder)
            guard clocks.first.sendWithoutWaiting(DomainServices.mintClock(over: clock, heldBy: .kernel)) else {
                panic("site: clock transfer failed")
            }

            let allowance = DomainServices.mintAllowance(over: pages, heldBy: domain.holder)
            #if SITE_TEST
                return StaticSiteGrant(
                    listeners: listeners.second, clocks: clocks.second, allowance: allowance,
                    linkFaults: DomainServices.duplicate(linkFaultSender, heldBy: domain.holder))
            #else
                return StaticSiteGrant(listeners: listeners.second, clocks: clocks.second, allowance: allowance)
            #endif
        }
    }
#endif
