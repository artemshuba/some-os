#if EFI_KERNEL
    import StaticSite
    import Support
    #if SITE_TEST
        import Synchronization
    #endif
    import someOS

    /// What each life of the web server is started with.
    ///
    /// - Context: Boot thread and the server's supervising thread, under the kernel lock.
    final class SiteLives: StreamServerLives {
        /// The port the site is served on.
        static let port: UInt16 = 8080

        /// How many connections the site has at once.
        static let connectionLimit = 8

        /// How many requests of the test build to break the driver can wait for the kernel.
        private static let linkFaultCapacity = 1

        #if SITE_TEST
            /// Where the test build's requests to break the driver arrive, each with where to say that the
            /// fault is armed.
            let linkFaults: Receiver<Sender<Bool>>

            /// Whether the thread that breaks the driver is to end.
            let breakingEnds = Atomic<Bool>(false)

            private let linkFaultSender: Sender<Sender<Bool>>
        #endif

        /// The right to read the published site; nil when there is no store that may hold one.
        private let storage: SupervisedStoreRight?

        /// The lives of a server whose deadlines are on `clock`, which reads the published site through `storage`, or
        /// serves the built-in one when that is nil.
        init(clock: DomainClock, storage: SupervisedStoreRight?) {
            self.storage = storage

            #if SITE_TEST
                let faults = DomainServices.makeChannel(
                    of: Sender<Bool>.self, capacity: Self.linkFaultCapacity, senderHeldBy: .kernel,
                    receiverHeldBy: .kernel)
                linkFaults = consume faults.second
                linkFaultSender = consume faults.first
            #endif

            // With a store, what each connection reads of it at once, too, and one manifest.
            let storePages = storage == nil ? 0 : (Self.connectionLimit + 1) * StaticSite.readPages
            super.init(
                port: Self.port, connectionLimit: Self.connectionLimit,
                pageLimit: Self.streamPages(forConnections: Self.connectionLimit) + storePages, clock: clock)
        }

        /// The grant of the next life, which runs as `domain`.
        func grant(for domain: TypedDomain) -> StaticSiteGrant {
            #if SITE_TEST
                return StaticSiteGrant(
                    listeners: makeListeners(for: domain), clocks: makeClocks(for: domain),
                    allowance: makeAllowance(for: domain), storage: makeStorageChannel(to: storage, for: domain),
                    linkFaults: DomainServices.duplicate(linkFaultSender, heldBy: domain.holder))
            #else
                return StaticSiteGrant(
                    listeners: makeListeners(for: domain), clocks: makeClocks(for: domain),
                    allowance: makeAllowance(for: domain), storage: makeStorageChannel(to: storage, for: domain))
            #endif
        }
    }
#endif
