#if SELFTEST_NET || SELFTEST_TCP
    import Support
    import Transport
    import someOS

    /// The way to a server of TCP streams: each life of the network service gets a grant for the
    /// server's port, and the server a new listener for it, so that no stream outlives its service.
    final class StreamServerLink {
        /// The port the server listens on.
        let port: UInt16

        /// How many connections the port may have at once.
        let connectionLimit: Int

        /// Where the server's listeners go.
        private let listeners: Sender<StreamListener>

        init(port: UInt16, connectionLimit: Int, listeners: consuming Sender<StreamListener>) {
            self.port = port
            self.connectionLimit = connectionLimit
            self.listeners = listeners
        }

        /// Sends the server a new listener, and returns the grant for the service it listens to; nil when
        /// the server takes no more.
        ///
        /// - Context: Boot thread.
        func nextGrant() -> ListenerGrant? {
            // Both ends travel in messages, which make them their receivers' own.
            let offers = DomainServices.makeChannel(
                of: StreamOffer.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: .kernel)

            guard listeners.sendWithoutWaiting(StreamListener(offers: offers.first)) else {
                return nil
            }

            return ListenerGrant(port: port, connectionLimit: connectionLimit, offers: offers.second)
        }
    }
#endif
