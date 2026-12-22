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

        /// Whether the server's supervisor let it go: no life of it is left, and none comes.
        var hasEnded = false

        #if SITE_TEST
            /// Where the test build's requests to break the driver arrive, each with where to say that the
            /// fault is armed.
            let linkFaults: Receiver<Sender<Bool>>

            /// Whether the thread that breaks the driver is to end.
            let breakingEnds = Atomic<Bool>(false)

            private let linkFaultSender: Sender<Sender<Bool>>
        #endif

        private let clock: DomainClock

        /// The right to read the published site; nil when there is no store that may hold one.
        private let storage: SupervisedStoreRight?

        private var count = 0

        /// The lives of a server whose deadlines are on `clock`, with `connectionLimit` connections at once, which
        /// reads the published site through `storage`, or serves the built-in one when that is nil.
        init(clock: DomainClock, connectionLimit: Int, storage: SupervisedStoreRight?) {
            link = StreamServerLink(port: Self.port, connectionLimit: connectionLimit)

            // A page for each stream's read and one for its write, for this life of the service and the
            // last, which may still be ending. With a store, what each connection reads of it at once, too,
            // and one manifest.
            let streamPages = 4 * connectionLimit
            pages = PageAccount(
                pageLimit: storage == nil ? streamPages : streamPages + (connectionLimit + 1) * StaticSite.readPages)
            self.clock = clock
            self.storage = storage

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
            let storage = makeStorageChannel(for: domain)
            #if SITE_TEST
                return StaticSiteGrant(
                    listeners: listeners.second, clocks: clocks.second, allowance: allowance, storage: storage,
                    linkFaults: DomainServices.duplicate(linkFaultSender, heldBy: domain.holder))
            #else
                return StaticSiteGrant(
                    listeners: listeners.second, clocks: clocks.second, allowance: allowance, storage: storage)
            #endif
        }

        /// A channel with where `domain` gets its right at each life of the storage domain, closed behind it; with
        /// nothing in it when there is no store.
        private func makeStorageChannel(for domain: TypedDomain) -> Receiver<SiteRights> {
            let channel = DomainServices.makeChannel(
                of: SiteRights.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: domain.holder)

            if let storage {
                guard channel.first.sendWithoutWaiting(storage.takeRights()) else {
                    panic("site: transfer of the right to the store failed")
                }
            }

            return channel.second
        }
    }
#endif
