#if SELFTEST_TCP
    import Support
    import Transport
    import someOS

    /// A port whose server breaks the rules: it offers a stream with a read already asked for, and no
    /// page to read into. The service must reset that connection, and nothing else.
    final class RoguePort: ListenerSource {
        /// The server's ends of the stream of the current life, kept so that only the rule it broke ends it.
        private var ends: Pair<Sender<StreamOffer>, Pair<Sender<StreamRequest>, Receiver<StreamReply>>>?

        override func nextGrant() -> ListenerGrant? {
            let offers = makeOffers()
            let requests = DomainServices.makeChannel(
                of: StreamRequest.self, capacity: StreamRequest.capacity, senderHeldBy: .kernel,
                receiverHeldBy: .kernel)
            let replies = DomainServices.makeChannel(
                of: StreamReply.self, capacity: StreamReply.capacity, senderHeldBy: .kernel, receiverHeldBy: .kernel)

            guard requests.first.sendWithoutWaiting(StreamRequest(.read, page: nil)),
                offers.first.sendWithoutWaiting(Pair(requests.second, replies.first))
            else {
                return nil
            }

            ends = .some(Pair(offers.first, Pair(requests.first, replies.second)))
            return ListenerGrant(port: port, connectionLimit: connectionLimit, offers: offers.second)
        }

        /// Lets the port go, in the life that has it.
        func close() {
            ends = nil
        }
    }
#endif
