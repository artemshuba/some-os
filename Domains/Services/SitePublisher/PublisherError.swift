import Store

/// Why the publisher did not do what a client asked.
enum PublisherError: Error {
    /// The client is gone, or the network: nobody waits for an answer.
    case clientGone

    /// The client is told why.
    case refused(PublisherRefusal)

    /// The store did not do its part.
    case store(StoreError)
}
