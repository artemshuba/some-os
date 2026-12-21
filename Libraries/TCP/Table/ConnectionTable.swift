/// The TCP connections of one IPv4 address: which segment is whose, who may send next, and how many
/// there can be.
///
/// Like ``Connection`` it has no clock, no task and no link. Give it every segment that has come, then
/// take ``nextSegment(into:now:)`` until that returns nil, and call that again at ``nextDeadline`` and
/// after each use of a connection. Connections that have something to send take turns, one segment each.
///
/// A connection whose peer has answered waits until ``accept(on:)`` gives it to an owner. It is the owner's
/// until ``release(_:)``: it can end, but its name stays good. ``nextChange()`` names the accepted
/// connections that something has happened to.
///
/// Where the way to a peer may be missing, ask ``nextDestination(now:)`` before each segment is made.
///
/// No segment makes the table's memory grow. Without a place for another connection a SYN is dropped,
/// and the peer sends it again.
public struct ConnectionTable {
    /// The room for one connection.
    struct Place {
        /// Whose the connection is.
        enum Stage {
            /// Nobody's yet: the peer has not answered the SYN.
            case halfOpen

            /// Nobody's yet: it waits in the ``Listener/arrivals`` of its port.
            case arrived

            /// Its owner's, who has its name.
            case accepted

            /// Nobody's any more. The place is free once the connection is over.
            case released
        }

        /// The buffers while there is no connection to use them.
        var idleBuffers: ConnectionBuffers?

        var connection: Connection?
        var key = ConnectionKey(remote: Endpoint(address: 0, port: 0), localPort: 0)
        var generation: UInt32 = 0

        /// Whether segments with ``key`` are for the connection. Once it is over they are not.
        var isIndexed = false

        /// Whose ``connection`` is, if there is one.
        var stage = Stage.released
    }

    /// An answer to a segment without a connection.
    struct Answer {
        let remoteAddress: UInt32
        let header: SegmentHeader
    }

    /// How many connections the table holds, and what each holds.
    public let limits: TableLimits
    private let initialSequence: InitialSequence

    /// The ports that take connections.
    var listeners: [Listener] = []

    /// Links the connections that wait to be accepted, each port's to each other.
    var arrivals: SlotLinks

    var places: [Place]
    private var freePlaces: [Int32]
    private var index: KeyIndex
    var deadlines: DeadlineQueue
    var waiting: TimeWaitTable

    /// The places that may have something to send.
    var ready: SlotQueue

    /// The places whose owners have not been told what happened.
    private var changed: SlotQueue

    /// The places with something to send that has to wait for its way.
    var postponed: SlotQueue

    /// The answers to send, at most ``TableLimits/answerCount`` with the postponed ones.
    var answers: [Answer] = []

    /// The answers that have to wait for their way.
    var postponedAnswers: [Answer] = []

    /// How many connections are ``Place/Stage/halfOpen``.
    var halfOpenCount = 0

    /// How many SYNs were dropped because the table or their port had no place for a connection.
    public private(set) var refusedConnectionCount = 0

    /// How many closed connections were forgotten early to make room for others.
    public var forgottenConnectionCount: Int { waiting.evictionCount }

    /// When ``nextSegment(into:now:)`` has something to do even if nothing else happens, or nil when it
    /// has not. Holds once that call has returned nil.
    public var nextDeadline: TransportInstant? { .earlier(deadlines.first?.deadline, waiting.nextDeadline) }

    /// A table without connections for the host at `localAddress`. `secret` is known to nobody else.
    public init(localAddress: UInt32, secret: HashKey, limits: TableLimits) {
        let count = limits.connectionCount

        self.limits = limits
        initialSequence = InitialSequence(secret: secret, localAddress: localAddress)
        places = []
        places.reserveCapacity(count)
        freePlaces = []
        freePlaces.reserveCapacity(count)
        index = KeyIndex(slotCount: count, secret: secret, localAddress: localAddress)
        deadlines = DeadlineQueue(slotCount: count)
        waiting = TimeWaitTable(limits: limits, secret: secret, localAddress: localAddress)
        ready = SlotQueue(slotCount: count)
        postponed = SlotQueue(slotCount: count)
        changed = SlotQueue(slotCount: count)
        arrivals = SlotLinks(slotCount: count)
        answers.reserveCapacity(limits.answerCount)

        for slot in 0..<count {
            places.append(Place(idleBuffers: ConnectionBuffers(limits: limits.connection)))
            freePlaces.append(Int32(count - 1 - slot))
        }
    }

    // MARK: - Using a connection

    /// The next accepted connection that something has happened to: there is something to read or room to
    /// write, or it has ended. Returns nil when there is none. It may name one for nothing.
    public mutating func nextChange() -> ConnectionID? {
        while let slot = changed.removeFirst() {
            if places[slot].connection != nil, places[slot].stage == .accepted {
                return ConnectionID(slot: Int32(slot), generation: places[slot].generation)
            }
        }

        return nil
    }

    /// The other end of the connection.
    public func remoteEndpoint(of id: ConnectionID) -> Endpoint { places[checked(id)].key.remote }

    /// The port of the connection at this host.
    public func localPort(of id: ConnectionID) -> UInt16 { places[checked(id)].key.localPort }

    /// Where the connection is.
    public func state(of id: ConnectionID) -> ConnectionState { places[checked(id)].connection?.state ?? .closed }

    /// How the connection ended, or nil while it has not.
    public func ending(of id: ConnectionID) -> ConnectionEnding? { places[checked(id)].connection?.ending }

    /// How many more bytes may be written now.
    public func writableByteCount(of id: ConnectionID) -> Int {
        places[checked(id)].connection?.writableByteCount ?? 0
    }

    /// See ``Connection/delaysSmallSegments``.
    public mutating func setDelaysSmallSegments(_ delays: Bool, of id: ConnectionID) {
        let slot = checked(id)
        places[slot].connection?.delaysSmallSegments = delays
        ready.append(slot)
    }

    /// See ``Connection/read(atMost:into:)``.
    public mutating func read(
        from id: ConnectionID, atMost limit: Int = .max, into output: inout MutableSpan<UInt8>
    ) -> ReadOutcome {
        let slot = checked(id)
        ready.append(slot)

        return places[slot].connection?.read(atMost: limit, into: &output) ?? .broken
    }

    /// See ``Connection/write(_:)``.
    public mutating func write(_ bytes: Span<UInt8>, to id: ConnectionID) -> WriteOutcome {
        let slot = checked(id)
        ready.append(slot)

        return places[slot].connection?.write(bytes) ?? .refused
    }

    /// See ``Connection/close()``.
    public mutating func close(_ id: ConnectionID) {
        let slot = checked(id)
        places[slot].connection?.close()
        ready.append(slot)
    }

    /// See ``Connection/abort()``. The connection still has to be released.
    public mutating func abort(_ id: ConnectionID) {
        let slot = checked(id)
        places[slot].connection?.abort()
        ready.append(slot)
    }

    /// Gives the connection back. What was written still goes to the peer, and then this side closes.
    /// A peer whose data nobody will read is told so with a reset (RFC 9293, 3.6.1).
    ///
    /// The name means nothing from here on.
    public mutating func release(_ id: ConnectionID) {
        let slot = checked(id)
        places[slot].stage = .released
        places[slot].generation &+= 1
        places[slot].connection?.close()
        refuseUnreadData(at: slot)
        ready.append(slot)
    }

    /// The place of `id`.
    ///
    /// - Precondition: it has not been released.
    private func checked(_ id: ConnectionID) -> Int {
        let slot = Int(id.slot)
        precondition(places[slot].generation == id.generation, "a released connection is not used")

        return slot
    }

    /// Gives up a released connection that has something to read.
    private mutating func refuseUnreadData(at slot: Int) {
        if places[slot].stage == .released {
            places[slot].connection?.refuseUnreadData()
        }
    }

    // MARK: - Receiving

    /// Takes a segment from `remoteAddress` to this host, its checksum verified.
    ///
    /// - Precondition: `payload` is the data `header` describes.
    public mutating func receive(
        _ payload: Span<UInt8>, under header: SegmentHeader, from remoteAddress: UInt32, now: TransportInstant
    ) {
        let key = ConnectionKey(
            remote: Endpoint(address: remoteAddress, port: header.sourcePort), localPort: header.destinationPort)

        if let slot = activeSlot(for: key, now: now) {
            if case .refused(let reset)? = places[slot].connection?.receive(payload, under: header, now: now) {
                answer(reset, to: remoteAddress)
            }

            refuseUnreadData(at: slot)
            noteState(at: slot)
            ready.append(slot)
            noteChange(at: slot)
            return
        }

        switch waiting.receive(header, of: key, now: now) {
        case .answer(let acknowledgment)?:
            answer(acknowledgment, to: remoteAddress)

        case .open(let last)?:
            open(key, with: header, after: last, now: now)

        case nil where header.opensConnection:
            open(key, with: header, after: nil, now: now)

        case nil:
            refuse(header, from: remoteAddress)

        case TimeWaitTable.Reply.none?:
            break
        }
    }

    /// The owner may keep the old name after TIME-WAIT. A new SYN still needs a fresh lookup.
    private mutating func activeSlot(for key: ConnectionKey, now: TransportInstant) -> Int? {
        guard let slot = index.slot(of: key, where: { places[$0].key == key }) else { return nil }
        guard places[slot].connection?.expireTimeWait(now: now) == true else { return slot }

        noteState(at: slot)
        deadlines.set(nil, for: slot)
        vacateIfDone(slot)
        return nil
    }

    /// Opens the connection `key` that the SYN `header` asks for, if its port takes connections and has a
    /// place for one. `last` is where an earlier one between the same ends stopped.
    private mutating func open(
        _ key: ConnectionKey, with header: SegmentHeader, after last: SequenceNumber?, now: TransportInstant
    ) {
        guard let listener = listenerIndex(of: key.localPort) else {
            refuse(header, from: key.remote.address)
            return
        }

        guard listeners[listener].connectionCount < listeners[listener].connectionLimit,
            halfOpenCount < limits.halfOpenCount, let free = freePlaces.popLast()
        else {
            refusedConnectionCount += 1
            return
        }

        let slot = Int(free)

        guard let buffers = places[slot].idleBuffers else {
            preconditionFailure("a free place has its buffers")
        }

        // The connection is the only holder of its buffers, so that writing to them copies nothing.
        places[slot].idleBuffers = nil
        places[slot].connection = Connection(
            answering: header, initialSequence: initialSequence.number(for: key, after: last, now: now),
            limits: limits.connection, buffers: buffers)
        places[slot].key = key
        places[slot].isIndexed = true
        places[slot].stage = .halfOpen
        listeners[listener].connectionCount += 1
        halfOpenCount += 1
        index.insert(slot, for: key)
        waiting.remove(key)
        ready.append(slot)
    }

    /// Has a segment without a connection answered with a reset.
    private mutating func refuse(_ header: SegmentHeader, from remoteAddress: UInt32) {
        if let reset = header.refusal() {
            answer(reset, to: remoteAddress)
        }
    }

    /// Has `header` sent, unless too many answers wait already. The peer then asks again.
    private mutating func answer(_ header: SegmentHeader, to remoteAddress: UInt32) {
        if answers.count + postponedAnswers.count < limits.answerCount {
            answers.append(Answer(remoteAddress: remoteAddress, header: header))
        }
    }

    // MARK: - Places

    /// Takes note of what the connection at `slot` has become.
    mutating func noteState(at slot: Int) {
        guard let connection = places[slot].connection else {
            return
        }

        if connection.state == .closed {
            // One that ended before it was accepted was never anybody's.
            abandonUnlessAccepted(slot)
        } else if places[slot].stage == .halfOpen, connection.state != .synchronizeReceived {
            halfOpenCount -= 1
            arrive(slot)
        }

        if places[slot].isIndexed, connection.isOver {
            places[slot].isIndexed = false
            index.remove(slot, for: places[slot].key)
            noteChange(at: slot)
        }
    }

    /// Has the owner of the connection at `slot`, if there is one, look at it.
    private mutating func noteChange(at slot: Int) {
        if places[slot].stage == .accepted {
            changed.append(slot)
        }
    }

    /// Frees the place at `slot` if its connection has nothing left to do for anybody. One in TIME-WAIT
    /// needs no buffers, and waits elsewhere.
    mutating func vacateIfDone(_ slot: Int) {
        guard places[slot].stage == .released, let connection = places[slot].connection else {
            return
        }

        if connection.state == .timeWait, let end = connection.waitEnd {
            places[slot].isIndexed = false
            index.remove(slot, for: places[slot].key)
            waiting.insert(
                places[slot].key, next: connection.outgoing.end, expected: connection.incoming.next, until: end)
        } else if !connection.isOver {
            return
        }

        places[slot].idleBuffers = ConnectionBuffers(
            reusing: connection.incoming.queue, connection.incoming.ranges, connection.outgoing.queue)
        places[slot].connection = nil
        deadlines.set(nil, for: slot)
        freePlaces.append(Int32(slot))

        if let listener = listenerIndex(of: places[slot].key.localPort) {
            listeners[listener].connectionCount -= 1
        }
    }
}
