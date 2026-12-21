/// What the connections of a table have for their peers, one segment after another.
extension ConnectionTable {
    /// The address of the host the next segment goes to, or nil when there is none now.
    ///
    /// The segment is not made yet. If it can go, take it with ``nextSegment(into:now:)``, or else have it
    /// wait with ``postponeNext()``.
    public mutating func nextDestination(now: TransportInstant) -> UInt32? {
        if let answer = answers.first {
            return answer.remoteAddress
        }

        return nextSlot(now: now).map { places[$0].key.remote.address }
    }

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
                remoteAddress: answer.remoteAddress, byteCount: answer.header.payload.upperBound, doubtsRoute: false)
        }

        guard let slot = nextSlot(now: now) else {
            return nil
        }

        let doubtsRoute = places[slot].connection?.doubtsRoute ?? false

        guard let byteCount = places[slot].connection?.nextSegment(into: &output, now: now) else {
            preconditionFailure("a connection gives the segment it said it has")
        }

        // It goes behind the others, in case it has more to send.
        _ = ready.removeFirst()
        noteState(at: slot)
        ready.append(slot)

        return OutgoingSegment(
            remoteAddress: places[slot].key.remote.address, byteCount: byteCount, doubtsRoute: doubtsRoute)
    }

    /// Has whoever ``nextDestination(now:)`` spoke of wait until ``resumePostponed()``, so that the others
    /// can send. Nothing is lost, and no time runs for a segment that was not made.
    public mutating func postponeNext() {
        if !answers.isEmpty {
            postponedAnswers.append(answers.removeFirst())
        } else if let slot = ready.removeFirst() {
            deadlines.set(nil, for: slot)
            postponed.append(slot)
        }
    }

    /// Has all that was postponed try again.
    public mutating func resumePostponed() {
        answers += postponedAnswers
        postponedAnswers.removeAll(keepingCapacity: true)

        while let slot = postponed.removeFirst() {
            ready.append(slot)
        }
    }

    /// The first place with a segment to send, which stays first in ``ready``. Those before it have
    /// nothing, and wait for their deadlines.
    private mutating func nextSlot(now: TransportInstant) -> Int? {
        waiting.expire(now: now)

        while let first = deadlines.first, first.deadline <= now {
            deadlines.set(nil, for: Int(first.slot))
            ready.append(Int(first.slot))
        }

        while let slot = ready.first {
            let hasSegment = places[slot].connection?.hasSegment(now: now) ?? false
            noteState(at: slot)

            if hasSegment {
                return slot
            }

            _ = ready.removeFirst()
            deadlines.set(places[slot].connection?.nextDeadline, for: slot)
            vacateIfDone(slot)
        }

        return nil
    }
}
