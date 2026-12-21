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

    let limits: ConnectionLimits
    var outgoing: SendStream
    var incoming: ReceiveStream

    /// Whether the answer to the peer's SYN is to be sent.
    var owesSynchronize = true

    /// Whether the peer is to be told that this side gave up.
    var owesReset = false

    /// Whether the peer has left so much unanswered that the way to it is in doubt, and nobody knows yet.
    var doubtsRoute = false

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

    /// Moves the next bytes that have come to the start of `output`, no more than `limit`.
    ///
    /// - Precondition: `output` is not empty, and `limit` is at least 1.
    public mutating func read(atMost limit: Int = .max, into output: inout MutableSpan<UInt8>) -> ReadOutcome {
        precondition(!output.isEmpty && limit > 0, "a read needs room for a byte")

        guard incoming.isEmpty else {
            return .bytes(incoming.read(atMost: limit, into: &output))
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
    mutating func end(_ ending: ConnectionEnding) {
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
}
