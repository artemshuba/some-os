#if EFI_KERNEL
    import SitePublisher
    import Support
    import someOS

    /// What each life of the publisher of the site is started with.
    ///
    /// - Context: Boot thread and the publisher's supervising thread, under the kernel lock.
    final class PublisherLives: StreamServerLives {
        /// The port the publisher takes sites on.
        static let port: UInt16 = 8081

        /// The right to change the published site.
        private let storage: SupervisedStoreRight

        /// The lives of a publisher whose deadlines are on `clock`, which changes the site through `storage`.
        init(clock: DomainClock, storage: SupervisedStoreRight) {
            self.storage = storage
            super.init(
                port: Self.port, connectionLimit: SitePublisher.connectionLimit,
                pageLimit: Self.streamPages(forConnections: SitePublisher.connectionLimit) + SitePublisher.storePages,
                clock: clock)
        }

        /// The grant of the next life, which runs as `domain`.
        func grant(for domain: TypedDomain) -> SitePublisherGrant {
            SitePublisherGrant(
                listeners: makeListeners(for: domain), clocks: makeClocks(for: domain),
                allowance: makeAllowance(for: domain), storage: makeStorageChannel(to: storage, for: domain))
        }
    }
#endif
