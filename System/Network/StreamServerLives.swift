#if EFI_KERNEL
    import Store
    import Support
    import Transport
    import someOS

    /// What the lives of a server of TCP streams share, and how a life after a fault finds the network service: it
    /// listens on the same port, in the life of the service under way.
    ///
    /// Apart from the server's supervisor, which keeps it, so that the two do not keep each other.
    ///
    /// - Context: Boot thread and the server's supervising thread, under the kernel lock.
    class StreamServerLives {
        /// How many listeners can wait for the server: the next life's comes while it may still end the
        /// streams of the last.
        private static let listenerCapacity = 2

        /// The way to the server's listeners.
        final let link: StreamServerLink

        /// The pages of the server.
        final let pages: PageAccount

        /// The life of the network service under way, which a server that started again listens to.
        final var currentLife: IPv4Life?

        /// Whether the server's supervisor let it go: no life of it is left, and none comes.
        final var hasEnded = false

        private let clock: DomainClock
        private var count = 0

        /// The lives of a server on `port` with `connectionLimit` connections at once, which may hold `pageLimit`
        /// pages and whose deadlines are on `clock`.
        init(port: UInt16, connectionLimit: Int, pageLimit: Int, clock: DomainClock) {
            link = StreamServerLink(port: port, connectionLimit: connectionLimit)
            pages = PageAccount(pageLimit: pageLimit)
            self.clock = clock
        }

        /// The pages of the streams of `connectionLimit` connections: one for each stream's read and one for its
        /// write, for this life of the network service and the last, which may still be ending.
        static func streamPages(forConnections connectionLimit: Int) -> Int {
            4 * connectionLimit
        }

        /// Where the next life, which runs as `domain`, gets its listeners. Asked once for each life.
        final func makeListeners(for domain: TypedDomain) -> Receiver<StreamListener> {
            count += 1

            let listeners = DomainServices.makeChannel(
                of: StreamListener.self, capacity: Self.listenerCapacity, senderHeldBy: .kernel,
                receiverHeldBy: domain.holder)
            link.reconnect(to: listeners.first)
            if count > 1 {
                currentLife?.listen(to: link)
            }

            return listeners.second
        }

        /// The clock of `domain`, which travels in a message, which makes it the server's own.
        final func makeClocks(for domain: TypedDomain) -> Receiver<MonotonicClock> {
            let clocks = DomainServices.makeChannel(
                of: MonotonicClock.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: domain.holder)
            guard clocks.first.sendWithoutWaiting(DomainServices.mintClock(over: clock, heldBy: .kernel)) else {
                panic("net: clock transfer failed")
            }

            return clocks.second
        }

        /// The pages of `domain`.
        final func makeAllowance(for domain: TypedDomain) -> PageAllowance {
            DomainServices.mintAllowance(over: pages, heldBy: domain.holder)
        }

        /// A channel with where `domain` gets `right` at each life of the storage domain, closed behind it; with
        /// nothing in it when there is no store.
        final func makeStorageChannel(
            to right: SupervisedStoreRight?, for domain: TypedDomain
        ) -> Receiver<Receiver<Sender<StoreRequest>>> {
            let channel = DomainServices.makeChannel(
                of: Receiver<Sender<StoreRequest>>.self, capacity: 1, senderHeldBy: .kernel,
                receiverHeldBy: domain.holder)

            if let right {
                guard channel.first.sendWithoutWaiting(right.takeRights()) else {
                    panic("net: transfer of the right to the store failed")
                }
            }

            return channel.second
        }
    }
#endif
