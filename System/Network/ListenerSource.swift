#if EFI_KERNEL || SELFTEST_NET || SELFTEST_TCP
    import Support
    import Transport
    import someOS

    /// A port that each life of the network service listens on, and what stands behind it: each life gets
    /// a grant of its own, so that no stream outlives its service.
    class ListenerSource {
        /// The port.
        let port: UInt16

        /// How many connections the port may have at once.
        let connectionLimit: Int

        init(port: UInt16, connectionLimit: Int) {
            self.port = port
            self.connectionLimit = connectionLimit
        }

        /// The grant for the next life of the service; nil when nobody listens any more.
        ///
        /// - Context: Thread, under the kernel lock.
        func nextGrant() -> ListenerGrant? {
            nil
        }

        /// A new channel of offers: the ends travel in messages, which make them their receivers' own.
        func makeOffers() -> Pair<Sender<StreamOffer>, Receiver<StreamOffer>> {
            DomainServices.makeChannel(
                of: StreamOffer.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: .kernel)
        }
    }
#endif
