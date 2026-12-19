/// The TCP connections of one IPv4 address: which segment is whose, who may send next, and how many
/// there can be.
///
/// Like ``Connection`` it has no clock, no task and no link. Give it every segment that has come, then
/// take ``nextSegment(into:now:)`` until that returns nil, and call that again at ``nextDeadline`` and
/// after each use of a connection. Connections that have something to send take turns, one segment each.
///
/// ``nextChange()`` names the connections that something has happened to, new ones among them. From then
/// on a connection is its owner's, until ``release(_:)``: it can end, but its name stays good.
///
/// No segment makes the table's memory grow. Without a place for another connection a SYN is dropped,
/// and the peer sends it again.
public struct ConnectionTable {
    /// The room for one connection.
    private struct Place {
        /// The buffers while there is no connection to use them.
        var idleBuffers: ConnectionBuffers?

        var connection: Connection?
        var key = ConnectionKey(remote: Endpoint(address: 0, port: 0), localPort: 0)
        var generation: UInt32 = 0

        /// Whether segments with ``key`` are for the connection. Once it is over they are not.
        var isIndexed = false

        /// Whether the connection counts as half open.
        var isHalfOpen = false

        /// Whether nobody will use the connection, so that the place is free once it is over.
        var isReleased = false
    }

    /// An answer to a segment without a connection.
    private struct Answer {
        let remoteAddress: UInt32
        let header: SegmentHeader
    }

    private let limits: TableLimits
    private let initialSequence: InitialSequence

    /// The ports that take connections.
    private var listeningPorts: [UInt16] = []

    private var places: [Place]
    private var freePlaces: [Int32]
    private var index: KeyIndex
    private var deadlines: DeadlineQueue
    private var waiting: TimeWaitTable

    /// The places that may have something to send.
    private var ready: SlotQueue

    /// The places whose owners have not been told what happened.
    private var changed: SlotQueue

    /// The answers to send, at most ``TableLimits/answerCount``.
    private var answers: [Answer] = []

    private var halfOpenCount = 0

    /// How many SYNs were dropped because there was no place for a connection.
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
        changed = SlotQueue(slotCount: count)
        answers.reserveCapacity(limits.answerCount)

        for slot in 0..<count {
            places.append(Place(idleBuffers: ConnectionBuffers(limits: limits.connection)))
            freePlaces.append(Int32(count - 1 - slot))
        }
    }

    // MARK: - Listening

    /// Takes connections to `port` from now on.
    public mutating func listen(on port: UInt16) {
        if !listeningPorts.contains(port) {
            listeningPorts.append(port)
        }
    }

    /// Takes no more connections to `port`. Those there are go on.
    public mutating func stopListening(on port: UInt16) {
        listeningPorts.removeAll { $0 == port }
    }

    // MARK: - Using a connection

    /// The next connection that something has happened to: it is new, there is something to read or room
    /// to write, or it has ended. Returns nil when there is none. It may name one for nothing.
    public mutating func nextChange() -> ConnectionID? {
        while let slot = changed.removeFirst() {
            if places[slot].connection != nil, !places[slot].isHalfOpen, !places[slot].isReleased {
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

    /// See ``Connection/read(into:)``.
    public mutating func read(from id: ConnectionID, into output: inout MutableSpan<UInt8>) -> ReadOutcome {
        let slot = checked(id)
        ready.append(slot)

        return places[slot].connection?.read(into: &output) ?? .broken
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
        places[slot].isReleased = true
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
        if places[slot].isReleased {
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
            changed.append(slot)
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

    /// Opens the connection `key` that the SYN `header` asks for, if its port takes connections and there
    /// is a place. `last` is where an earlier one between the same ends stopped.
    private mutating func open(
        _ key: ConnectionKey, with header: SegmentHeader, after last: SequenceNumber?, now: TransportInstant
    ) {
        guard listeningPorts.contains(key.localPort) else {
            refuse(header, from: key.remote.address)
            return
        }

        guard halfOpenCount < limits.halfOpenCount, let free = freePlaces.popLast() else {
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
        places[slot].isHalfOpen = true
        places[slot].isReleased = false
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
        if answers.count < limits.answerCount {
            answers.append(Answer(remoteAddress: remoteAddress, header: header))
        }
    }

    // MARK: - Sending

    /// Leaves the next segment to send at the start of `output`, its checksum zero, and returns how long
    /// it is and where it goes. Returns nil when there is none now.
    ///
    /// The segment counts as sent, so it has to go.
    ///
    /// - Precondition: `output` holds ``ConnectionLimits/outputByteCount`` bytes.
    public mutating func nextSegment(into output: inout MutableSpan<UInt8>, now: TransportInstant) -> OutgoingSegment? {
        precondition(output.count >= limits.connection.outputByteCount, "a segment needs a whole output buffer")

        if !answers.isEmpty {
            let answer = answers.removeFirst()
            answer.header.store(into: &output)
            return OutgoingSegment(
                remoteAddress: answer.remoteAddress, byteCount: answer.header.payload.upperBound)
        }

        waiting.expire(now: now)

        while let first = deadlines.first, first.deadline <= now {
            deadlines.set(nil, for: Int(first.slot))
            ready.append(Int(first.slot))
        }

        while let slot = ready.removeFirst() {
            let byteCount = places[slot].connection?.nextSegment(into: &output, now: now)
            noteState(at: slot)

            if let byteCount {
                ready.append(slot)
                return OutgoingSegment(remoteAddress: places[slot].key.remote.address, byteCount: byteCount)
            }

            deadlines.set(places[slot].connection?.nextDeadline, for: slot)
            vacateIfDone(slot)
        }

        return nil
    }

    // MARK: - Places

    /// Takes note of what the connection at `slot` has become.
    private mutating func noteState(at slot: Int) {
        guard let connection = places[slot].connection else {
            return
        }

        if places[slot].isHalfOpen, connection.state != .synchronizeReceived {
            places[slot].isHalfOpen = false
            halfOpenCount -= 1
            // One that ended before it was established was never anybody's.
            places[slot].isReleased = connection.state == .closed
        }

        if places[slot].isIndexed, connection.isOver {
            places[slot].isIndexed = false
            index.remove(slot, for: places[slot].key)
            changed.append(slot)
        }
    }

    /// Frees the place at `slot` if its connection has nothing left to do for anybody. One in TIME-WAIT
    /// needs no buffers, and waits elsewhere.
    private mutating func vacateIfDone(_ slot: Int) {
        guard places[slot].isReleased, let connection = places[slot].connection else {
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
    }
}
