import someOS

extension Sender where Message == StreamReply {
    /// Sends `reply` without waiting: a server that does not take its answers cannot stop the network
    /// service. Returns false, and drops the answer, when there is no room or nobody listens.
    public func offer(_ reply: consuming StreamReply) -> Bool { sendWithoutWaiting(reply) }
}
