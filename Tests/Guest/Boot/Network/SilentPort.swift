#if SELFTEST_TCP
    import Transport
    import someOS

    /// A port whose server never accepts: it holds the way to make offers, and makes none. The service
    /// must keep the port's connections within its own limit, and take those of other ports.
    final class SilentPort: ListenerSource {
        /// The offers of the current life, which never come.
        private var offers: Sender<StreamOffer>?

        override func nextGrant() -> ListenerGrant? {
            let offers = makeOffers()
            self.offers = .some(offers.first)
            return ListenerGrant(port: port, connectionLimit: connectionLimit, offers: offers.second)
        }

        /// Lets the port go, in the life that has it.
        func close() {
            offers = nil
        }
    }
#endif
