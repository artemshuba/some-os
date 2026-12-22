import someOS

/// The network service's ends of a stream that a server waits to accept: where the server's requests
/// come, and where the service answers.
public typealias StreamOffer = Pair<Receiver<StreamRequest>, Sender<StreamReply>>
