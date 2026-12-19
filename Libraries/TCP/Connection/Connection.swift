/// One TCP connection that a peer opened (RFC 9293).
///
/// It reads and writes segments, and does nothing by itself: it has no clock, no task and no link, and
/// knows its peer's port but not its address. After each call, and at ``nextDeadline``, its owner calls
/// ``nextSegment(into:now:)`` until that returns nil. Segments that came together are all received
/// before that, so that one acknowledgment answers them (RFC 9293, MUST-58).
///
/// Whatever a segment says, its worst is to end this connection. The memory is the ``ConnectionBuffers``
/// the connection is made with, and no segment makes it grow.
public struct Connection {
    /// The port of this side.
    public let localPort: UInt16

    /// The port of the peer.
    public let remotePort: UInt16

    /// Whether a short segment waits until everything sent before is acknowledged, which spares the
    /// link many small ones (RFC 9293, 3.7.4, the Nagle algorithm). A protocol of short questions and
    /// answers turns it off.
    public var delaysSmallSegments = true

    /// Where the connection is.
    public private(set) var state = ConnectionState.synchronizeReceived

    /// How the connection ended, or nil while it has not.
    public private(set) var ending: ConnectionEnding?

    private let limits: ConnectionLimits
    private(set) var outgoing: SendStream
    private(set) var incoming: ReceiveStream

    /// Whether the answer to the peer's SYN is to be sent.
    private var owesSynchronize = true

    /// Whether the peer is to be told that this side gave up.
    private var owesReset = false

    /// When the connection ends by itself, while it is in ``ConnectionState/finishWait2`` or
    /// ``ConnectionState/timeWait``.
    private(set) var waitEnd: TransportInstant?

    /// Whether nothing is left to send and nothing will come: the owner may forget the connection once
    /// it has read what it wants.
    public var isOver: Bool { state == .closed && !owesReset }

    /// Whether something has come that was not read.
    public var hasUnreadData: Bool { !incoming.isEmpty }

    /// How many more bytes may be written now.
    public var writableByteCount: Int { maySend ? outgoing.freeCount : 0 }

    /// When ``nextSegment(into:now:)`` has something to do even if nothing else happens, or nil when it
    /// has not. Holds once that call has returned nil.
    public var nextDeadline: TransportInstant? {
        guard state != .closed else {
            return nil
        }

        return .earlier(waitEnd, .earlier(incoming.deadline, outgoing.deadline))
    }

    /// Whether this side may still write.
    private var maySend: Bool { state == .established || state == .closeWait }

    /// The connection that the SYN `header` opens, with its bytes in `buffers`.
    ///
    /// `initialSequence` is the number of this side's SYN. One that a stranger can guess lets that
    /// stranger send in the peer's name (RFC 9293, 3.4.1). Data that came with the SYN is not taken:
    /// it is not acknowledged, so the peer sends it again.
    ///
    /// - Precondition: ``SegmentHeader/opensConnection`` is true, and `buffers` were made for `limits`.
    public init(
        answering header: SegmentHeader, initialSequence: SequenceNumber, limits: ConnectionLimits,
        buffers: ConnectionBuffers
    ) {
        precondition(header.opensConnection, "only a SYN opens a connection")

        localPort = header.destinationPort
        remotePort = header.sourcePort
        self.limits = limits
        outgoing = SendStream(initial: initialSequence, answering: header, limits: limits, queue: buffers.written)
        incoming = ReceiveStream(
            initial: header.sequence, limits: limits, queue: buffers.received, ranges: buffers.ranges)
    }

    // MARK: - Using the connection

    /// Moves the next bytes that have come to the start of `output`.
    ///
    /// - Precondition: `output` is not empty.
    public mutating func read(into output: inout MutableSpan<UInt8>) -> ReadOutcome {
        precondition(!output.isEmpty, "a read needs room for a byte")

        guard incoming.isEmpty else {
            return .bytes(incoming.read(into: &output))
        }

        if state == .closed, ending != .finished {
            return .broken
        }

        return incoming.isFinished ? .finished : .empty
    }

    /// Takes bytes for the peer, as many as there is room for.
    public mutating func write(_ bytes: Span<UInt8>) -> WriteOutcome {
        maySend ? .accepted(outgoing.append(bytes)) : .refused
    }

    /// Ends this side's stream after what has been written. The peer may still send, and what it sends
    /// may still be read.
    public mutating func close() {
        guard state == .synchronizeReceived || maySend else {
            return
        }

        // Before the peer has answered the SYN, the FIN waits until it has.
        outgoing.requestFinish()
        state = state.afterClose
    }

    /// Gives the connection up. What has not been sent or read is lost, and the peer is told unless it
    /// has closed as well (RFC 9293, 3.10.5).
    public mutating func abort() {
        guard state != .closed else { return }
        owesReset = state.resetsOnAbort
        end(.aborted)
    }

    /// Releasing the read side loses these bytes even when they came with the peer's FIN.
    /// Unlike an explicit abort after both FINs, this still owes the peer a reset (RFC 9293, 3.6.1).
    mutating func refuseUnreadData() {
        guard hasUnreadData, state != .closed else { return }
        owesReset = true
        end(.aborted)
    }

    // MARK: - Receiving

    /// Takes a segment between this connection's two ends, in the order RFC 9293, 3.10.7.4 gives.
    ///
    /// - Precondition: `payload` is the data `header` describes.
    public mutating func receive(
        _ payload: Span<UInt8>, under header: SegmentHeader, now: TransportInstant
    ) -> SegmentOutcome {
        precondition(payload.count == header.payload.count, "a header comes with its own data")

        if state == .closed || expireTimeWait(now: now) {
            return refusal(of: header)
        }

        guard !isRepeatedSynchronize(header) else {
            // The answer was lost, or is late.
            owesSynchronize = true
            return .dropped
        }

        guard incoming.isAcceptable(header) else {
            return receiveOutsideWindow(header, now: now)
        }

        guard header.flags.isDisjoint(with: [.reset, .synchronize]) else {
            return receiveInterruption(header, now: now)
        }

        guard let acknowledgment = header.acknowledgment else {
            return .dropped
        }

        if state == .synchronizeReceived {
            guard outgoing.isNew(acknowledgment) else {
                return refusal(of: header)
            }

            state = outgoing.isFinishRequested ? .finishWait1 : .established
        } else if !outgoing.isPlausible(acknowledgment) {
            incoming.challenge(header, now: now)
            return .dropped
        }

        outgoing.acknowledge(acknowledgment, under: header, now: now)

        if outgoing.isFinishAcknowledged {
            enter(state.afterFinishAcknowledged, now: now)
        }

        receiveText(payload, under: header, now: now)

        return .accepted
    }

    /// A segment received at the timer boundary can precede the owner's next timer poll.
    mutating func expireTimeWait(now: TransportInstant) -> Bool {
        guard state == .timeWait, let waitEnd, waitEnd <= now else { return false }
        end(.finished)
        return true
    }

    /// Whether `header` is the SYN that opened this connection, once more.
    private func isRepeatedSynchronize(_ header: SegmentHeader) -> Bool {
        state == .synchronizeReceived && header.flags == .synchronize && header.acknowledgment == nil
            && header.sequence.advanced(by: 1) == incoming.next
    }

    /// Answers a segment none of which is new, unless it is a reset.
    private mutating func receiveOutsideWindow(_ header: SegmentHeader, now: TransportInstant) -> SegmentOutcome {
        guard !header.flags.contains(.reset) else {
            return .dropped
        }

        // The peer did not get the acknowledgment of its FIN, and has to be answered as long again.
        if state == .timeWait, header.flags.contains(.finish),
            header.sequence.advanced(by: header.sequenceCount) == incoming.next
        {
            waitEnd = state.deadline(from: now, limits: limits)
        }

        incoming.challenge(header, now: now)

        return .dropped
    }

    /// Takes a reset or a SYN inside the window.
    ///
    /// A stranger can hit the window by chance, but hardly the very number expected. Anything else has
    /// the peer asked: one that did reset the connection answers with a reset that fits (RFC 5961, 3.2
    /// and 4.2).
    private mutating func receiveInterruption(_ header: SegmentHeader, now: TransportInstant) -> SegmentOutcome {
        if header.flags.contains(.reset) {
            guard header.sequence == incoming.next else {
                incoming.challenge(header, now: now)
                return .dropped
            }

            // In TIME-WAIT both streams are whole already, and nothing is lost.
            end(state == .timeWait ? .finished : .reset)
            return .accepted
        }

        guard state == .synchronizeReceived else {
            incoming.challenge(header, now: now)
            return .dropped
        }

        // The peer has begun anew. The connection goes, and the peer's next SYN opens another.
        end(.reset)

        return .accepted
    }

    /// Takes the data and the FIN while the peer's stream is open. After its FIN there can be neither.
    private mutating func receiveText(_ payload: Span<UInt8>, under header: SegmentHeader, now: TransportInstant) {
        guard state.takesData else {
            return
        }

        if incoming.receive(payload, under: header, now: now) {
            enter(state.afterPeersFinish, now: now)
        } else if state == .finishWait2 {
            // The peer still has something to say.
            waitEnd = state.deadline(from: now, limits: limits)
        }
    }

    /// Moves to `newState`, unless the connection is there already.
    private mutating func enter(_ newState: ConnectionState, now: TransportInstant) {
        guard newState != state else {
            return
        }

        if newState == .closed {
            end(.finished)
            return
        }

        state = newState
        waitEnd = state.deadline(from: now, limits: limits)
    }

    /// Ends the connection. Only one that finished leaves something to read.
    private mutating func end(_ ending: ConnectionEnding) {
        state = .closed
        self.ending = ending
        waitEnd = nil

        if ending != .finished {
            incoming.discard()
        }
    }

    /// The reset for a segment that does not fit the connection.
    private func refusal(of header: SegmentHeader) -> SegmentOutcome {
        header.refusal().map { .refused($0) } ?? .dropped
    }

    // MARK: - Sending

    /// Leaves the next segment to send at the start of `output`, its checksum zero, and returns its
    /// length. Returns nil when there is none now.
    ///
    /// The segment counts as sent, so it has to go.
    ///
    /// - Precondition: `output` holds ``ConnectionLimits/outputByteCount`` bytes.
    public mutating func nextSegment(into output: inout MutableSpan<UInt8>, now: TransportInstant) -> Int? {
        precondition(output.count >= limits.outputByteCount, "a segment needs a whole output buffer")

        noteTime(now)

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
        case .none: break
        case .retry: owesSynchronize = state == .synchronizeReceived
        case .giveUp: end(.unanswered)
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
