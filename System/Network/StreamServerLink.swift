#if EFI_KERNEL || SELFTEST_NET || SELFTEST_TCP
    import Support
    import Transport
    import someOS

    /// The way to a server of TCP streams in a domain: each life of the network service gets a grant for
    /// the server's port, and the server a new listener for it.
    final class StreamServerLink: ListenerSource {
        /// Where the server's listeners go: those of its current life, when it has lives of its own.
        private var listeners: Sender<StreamListener>?

        /// A link to the server whose listeners go to `listeners`; with none, to no server until
        /// ``reconnect(to:)``.
        init(port: UInt16, connectionLimit: Int, listeners: consuming Sender<StreamListener>? = nil) {
            self.listeners = listeners
            super.init(port: port, connectionLimit: connectionLimit)
        }

        /// Sends the next listeners to `listeners`, those of a new life of the server.
        func reconnect(to listeners: consuming Sender<StreamListener>) {
            self.listeners = .some(listeners)
        }

        /// Lets the server go: it gets no more listeners, and ends once it served its last.
        func disconnect() {
            listeners = nil
        }

        /// Sends the server a new listener, and returns the grant for the service it listens to; nil when
        /// the server takes no more.
        override func nextGrant() -> ListenerGrant? {
            let offers = makeOffers()

            guard listeners?.sendWithoutWaiting(StreamListener(offers: offers.first)) == true else {
                return nil
            }

            return ListenerGrant(port: port, connectionLimit: connectionLimit, offers: offers.second)
        }
    }
#endif
