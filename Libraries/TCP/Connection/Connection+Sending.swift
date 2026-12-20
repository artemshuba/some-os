/// What a connection has for its peer, and when.
extension Connection {
    /// Whether ``nextSegment(into:now:)`` has a segment to give at this moment. It stays there until it
    /// is taken, so the owner can first see to the way it goes.
    public mutating func hasSegment(now: TransportInstant) -> Bool {
        noteTime(now)

        if owesReset || state == .synchronizeReceived && owesSynchronize {
            return true
        }

        guard state != .closed else {
            return false
        }

        return state != .synchronizeReceived
            && outgoing.nextPortion(delaysSmallSegments: delaysSmallSegments, now: now) != nil
            || incoming.owesAcknowledgment(now: now)
    }

    /// Leaves the next segment to send at the start of `output`, its checksum zero, and returns its
    /// length. Returns nil when there is none now.
    ///
    /// The segment counts as sent, so it has to go.
    ///
    /// - Precondition: `output` holds ``ConnectionLimits/outputByteCount`` bytes.
    public mutating func nextSegment(into output: inout MutableSpan<UInt8>, now: TransportInstant) -> Int? {
        precondition(output.count >= limits.outputByteCount, "a segment needs a whole output buffer")

        noteTime(now)
        doubtsRoute = false

        if owesReset {
            owesReset = false
            return store(segment(.reset, window: 0), into: &output)
        }

        if state == .synchronizeReceived, owesSynchronize {
            return storeSynchronize(into: &output, now: now)
        }

        // Only data and the FIN wait for the peer's answer. An acknowledgment does not.
        if state != .synchronizeReceived, state != .closed,
            let portion = outgoing.nextPortion(delaysSmallSegments: delaysSmallSegments, now: now)
        {
            return store(portion, into: &output, now: now)
        }

        guard state != .closed, incoming.owesAcknowledgment(now: now) else {
            return nil
        }

        return store(segment(window: incoming.acknowledge()), into: &output)
    }

    /// Does what has been waiting for this moment.
    private mutating func noteTime(_ now: TransportInstant) {
        if let waitEnd, waitEnd <= now {
            // A peer that never closes holds a place for nothing, and hears that it is gone.
            owesReset = state == .finishWait2
            end(state == .timeWait ? .finished : .unanswered)
        }

        guard state != .closed else {
            return
        }

        switch outgoing.expire(now: now) {
        case .none:
            break

        case .retry:
            owesSynchronize = state == .synchronizeReceived
            doubtsRoute = doubtsRoute || outgoing.isPeerSilent

        case .giveUp:
            end(.unanswered)
        }
    }

    /// Stores the answer to the peer's SYN.
    private mutating func storeSynchronize(into output: inout MutableSpan<UInt8>, now: TransportInstant) -> Int {
        let header = SegmentHeader(
            from: localPort, to: remotePort, sequence: outgoing.unacknowledged, acknowledgment: incoming.next,
            flags: .synchronize, window: incoming.acknowledge(),
            maximumSegmentSize: UInt16(limits.segmentByteCount))

        owesSynchronize = false
        outgoing.didSendSynchronize(now: now)

        return store(header, into: &output)
    }

    /// Stores a segment with data, the FIN or both. It acknowledges what has come as well.
    private mutating func store(
        _ portion: SendStream.Portion, into output: inout MutableSpan<UInt8>, now: TransportInstant
    ) -> Int {
        var flags: SegmentFlags = portion.finishes ? .finish : []

        if portion.isLast, portion.byteCount > 0 {
            flags.insert(.push)
        }

        let header = segment(
            flags, at: outgoing.number(of: portion), window: incoming.acknowledge(),
            payloadByteCount: portion.byteCount)
        outgoing.send(portion, into: &output, at: header.payload.lowerBound, now: now)

        return store(header, into: &output)
    }

    /// The header of a segment at `sequence`, or at the first number never sent, which acknowledges all
    /// that has come.
    private func segment(
        _ flags: SegmentFlags = [], at sequence: SequenceNumber? = nil, window: UInt16, payloadByteCount: Int = 0
    ) -> SegmentHeader {
        SegmentHeader(
            from: localPort, to: remotePort, sequence: sequence ?? outgoing.end, acknowledgment: incoming.next,
            flags: flags, window: window, payloadByteCount: payloadByteCount)
    }

    /// Stores `header`. Returns the length of its segment.
    private func store(_ header: SegmentHeader, into output: inout MutableSpan<UInt8>) -> Int {
        header.store(into: &output)
        return header.payload.upperBound
    }
}
