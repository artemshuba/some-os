/// The ports that take connections, and the connections nobody has accepted yet.
extension ConnectionTable {
    /// Takes connections to `port` from now on, as long as they hold fewer than `connectionLimit` places.
    ///
    /// Every connection to the port holds a place from its SYN until it is over and released, whether it
    /// was accepted or not. Beyond the limit a SYN is dropped, so an owner that accepts nothing fills its
    /// own port and no other, provided that the limits of all ports together fit the table.
    ///
    /// A port that takes connections already goes on with the new limit, and keeps those that wait.
    public mutating func listen(on port: UInt16, connectionLimit: Int) {
        if let index = listenerIndex(of: port) {
            listeners[index].connectionLimit = connectionLimit
            return
        }

        // Connections accepted before the port last stopped may still be there.
        let count = places.count { $0.connection != nil && $0.key.localPort == port }
        listeners.append(Listener(port: port, connectionLimit: connectionLimit, connectionCount: count))
    }

    /// Takes no more connections to `port`, and resets those that nobody has accepted. The accepted ones
    /// go on.
    public mutating func stopListening(on port: UInt16) {
        guard let index = listenerIndex(of: port) else {
            return
        }

        listeners.remove(at: index)

        for slot in places.indices where places[slot].key.localPort == port {
            abandonUnlessAccepted(slot)
        }
    }

    /// The connection to `port` that has waited longest, which is the caller's from now on, or nil when
    /// none waits.
    ///
    /// What has come on it before is not a change that ``nextChange()`` tells of: look for it first.
    public mutating func accept(on port: UInt16) -> ConnectionID? {
        guard let index = listenerIndex(of: port),
            let slot = arrivals.removeFirst(from: &listeners[index].arrivals)
        else {
            return nil
        }

        places[slot].stage = .accepted

        return ConnectionID(slot: Int32(slot), generation: places[slot].generation)
    }

    /// Where the listener of `port` stands in ``listeners``, or nil when the port takes no connections.
    func listenerIndex(of port: UInt16) -> Int? {
        listeners.firstIndex { $0.port == port }
    }

    /// Has the connection at `slot`, whose peer has answered, wait to be accepted.
    mutating func arrive(_ slot: Int) {
        guard let listener = listenerIndex(of: places[slot].key.localPort) else {
            preconditionFailure("a port that stops listening gives up its half-open connections")
        }

        places[slot].stage = .arrived
        arrivals.append(slot, to: &listeners[listener].arrivals)
    }

    /// Gives up the connection at `slot` if it has had no owner yet. Its peer is told, unless it is over.
    mutating func abandonUnlessAccepted(_ slot: Int) {
        switch places[slot].stage {
        case .halfOpen:
            halfOpenCount -= 1

        case .arrived:
            // A port that has just stopped listening has no list any more.
            if let listener = listenerIndex(of: places[slot].key.localPort) {
                arrivals.remove(slot, from: &listeners[listener].arrivals)
            }

        case .accepted, .released:
            return
        }

        places[slot].stage = .released
        places[slot].connection?.abort()
        ready.append(slot)
    }
}
