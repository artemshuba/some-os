import someOS

/// The right to one connection that a server accepted: to read what its peer sends, to write to it, and
/// to end what is written.
///
/// One task uses it at a time. Each lane, reading and writing, has at most one request under way. A wait
/// that is cancelled or runs out leaves its request under way, and the next operation of that lane takes
/// its outcome: no byte is lost or sent twice.
///
/// A stream let go after ``finish()`` closes once the peer has what was written. One let go before is
/// reset, so that its peer cannot take a cut stream for a whole one. Bytes that came and were not read
/// reset it too (RFC 9293, 3.6.1).
public struct ByteStream: ~Copyable, Transferable {
    /// The other end.
    public let peer: StreamPeer

    let requests: Sender<StreamRequest>
    let replies: Receiver<StreamReply>

    /// A page that came back, for the next read.
    var spare: PageBuffer?

    /// The answer of each lane that came while the other one was waited for.
    var earlyRead: StreamReply?
    var earlyWrite: StreamReply?

    /// Whether a request of each lane is under way.
    var isReading = false
    var isWriting = false

    /// Whether the network service said that the stream is over.
    var isBroken = false

    /// Whether the peer has ended its bytes, and all were read.
    var hasEnded = false

    /// The stream to `peer` that `requests` and `replies` lead to.
    init(peer: StreamPeer, requests: consuming Sender<StreamRequest>, replies: consuming Receiver<StreamReply>) {
        self.peer = peer
        self.requests = requests
        self.replies = replies
        spare = nil
        earlyRead = nil
        earlyWrite = nil
    }

    /// A stream carries the capabilities of its channels, and of the pages it holds.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { stream, visit in
            Sender<StreamRequest>.transferWitness.visitSlots(stream.requests, visit)
            Receiver<StreamReply>.transferWitness.visitSlots(stream.replies, visit)
            PageBuffer?.transferWitness.visitSlots(stream.spare, visit)
            StreamReply?.transferWitness.visitSlots(stream.earlyRead, visit)
            StreamReply?.transferWitness.visitSlots(stream.earlyWrite, visit)
        }
    }

    // MARK: - Reading

    /// At least one byte of what the peer sent, in a page, or nil once the peer has ended its bytes and
    /// all were read.
    ///
    /// The page comes from `allowance`, unless one came back from the service before: the page of a write
    /// or of the end.
    public mutating func read(using allowance: borrowing PageAllowance) async throws(StreamError) -> StreamBytes? {
        guard try await startRead(using: allowance) else {
            return nil
        }

        return try finishRead(try await reply(on: .read))
    }

    /// ``read(using:)``, or ``StreamError/timedOut`` once `deadline` has come on `clock`.
    public mutating func read(
        using allowance: borrowing PageAllowance, until deadline: ClockInstant, on clock: borrowing MonotonicClock
    ) async throws(StreamError) -> StreamBytes? {
        guard try await startRead(using: allowance) else {
            return nil
        }

        return try finishRead(try await reply(on: .read, until: deadline, on: clock))
    }

    // MARK: - Writing

    /// Sends `bytes` after those written before, and returns once the connection has taken every one.
    /// Their page is kept for the next read.
    public mutating func write(_ bytes: consuming StreamBytes) async throws(StreamError) {
        if isWriting {
            try finishWrite(try await reply(on: .write))
        }

        try await send(.write(bytes.count), page: bytes.page)
        try finishWrite(try await reply(on: .write))
    }

    /// ``write(_:)``, or ``StreamError/timedOut`` once `deadline` has come on `clock`. The bytes go on.
    public mutating func write(
        _ bytes: consuming StreamBytes, until deadline: ClockInstant, on clock: borrowing MonotonicClock
    ) async throws(StreamError) {
        if isWriting {
            try finishWrite(try await reply(on: .write, until: deadline, on: clock))
        }

        try await send(.write(bytes.count), page: bytes.page)
        try finishWrite(try await reply(on: .write, until: deadline, on: clock))
    }

    /// Ends the bytes to the peer after those written. The peer's bytes can still be read.
    public mutating func finish() async throws(StreamError) {
        if isWriting {
            try finishWrite(try await reply(on: .write))
        }

        try await send(.finish)
        try finishWrite(try await reply(on: .write))
    }

    // MARK: - Requests and answers

    /// Asks for bytes, unless that is under way already. Returns false when the peer has ended them.
    private mutating func startRead(using allowance: borrowing PageAllowance) async throws(StreamError) -> Bool {
        guard !hasEnded else {
            return false
        }

        guard !isReading else {
            return true
        }

        let page: PageBuffer

        if let kept = spare.take() {
            page = kept
        } else {
            do throws(PageError) {
                page = try allowance.take(pages: 1)
            } catch {
                throw .outOfResources
            }
        }

        try await send(.read, page: page)
        return true
    }

    /// The bytes of a read's answer, or nil for the end.
    private mutating func finishRead(_ reply: consuming StreamReply) throws(StreamError) -> StreamBytes? {
        var reply = reply

        guard let page = reply.page.take() else {
            isBroken = true
            throw .broken
        }

        if case .read(let count) = reply.kind, count > 0, count <= page.byteCount {
            return StreamBytes(page, count: count)
        }

        keep(page)

        guard reply.kind == .ended else {
            isBroken = true
            throw .broken
        }

        hasEnded = true
        return nil
    }

    /// Takes the answer to a write or the end.
    private mutating func finishWrite(_ reply: consuming StreamReply) throws(StreamError) {
        var reply = reply
        keep(reply.page.take())

        guard reply.kind == .written || reply.kind == .finished else {
            isBroken = true
            throw .broken
        }
    }

    /// Sends a request of `kind`, which is under way from then on.
    private mutating func send(_ kind: StreamRequestKind, page: consuming PageBuffer? = nil) async throws(StreamError) {
        guard !isBroken else {
            throw .broken
        }

        do throws(ChannelError) {
            try await requests.send(StreamRequest(kind, page: page))
        } catch {
            // A stream that is over says so before its requests find nobody.
            while let early = replies.receiveWithoutWaiting() {
                file(early)
            }

            throw StreamError(error, broken: isBroken)
        }

        switch kind.lane {
        case .read: isReading = true
        case .write: isWriting = true
        }
    }

    /// The answer of `lane`, which has a request under way.
    private mutating func reply(on lane: StreamLane) async throws(StreamError) -> StreamReply {
        while true {
            if let early = takeEarly(lane) {
                return early
            }

            guard !isBroken else {
                throw .broken
            }

            let reply: StreamReply

            do throws(ChannelError) {
                reply = try await replies.receive()
            } catch {
                throw StreamError(error, broken: isBroken)
            }

            if reply.kind.lane == lane {
                end(lane)
                return reply
            }

            file(reply)
        }
    }

    /// ``reply(on:)``, or ``StreamError/timedOut`` once `deadline` has come on `clock`.
    private mutating func reply(
        on lane: StreamLane, until deadline: ClockInstant, on clock: borrowing MonotonicClock
    ) async throws(StreamError) -> StreamReply {
        while true {
            if let early = takeEarly(lane) {
                return early
            }

            guard !isBroken else {
                throw .broken
            }

            let reply: StreamReply?

            do throws(ChannelError) {
                reply = try await replies.receive(until: deadline, on: clock)
            } catch {
                throw StreamError(error, broken: isBroken)
            }

            guard let reply else {
                throw .timedOut
            }

            if reply.kind.lane == lane {
                end(lane)
                return reply
            }

            file(reply)
        }
    }

    /// The answer of `lane` that came early, which ends its request, or nil when none did.
    private mutating func takeEarly(_ lane: StreamLane) -> StreamReply? {
        let early: StreamReply

        switch lane {
        case .read:
            guard let answer = earlyRead.take() else { return nil }
            early = answer

        case .write:
            guard let answer = earlyWrite.take() else { return nil }
            early = answer
        }

        end(lane)
        return early
    }

    /// Notes that the request of `lane` has its answer.
    private mutating func end(_ lane: StreamLane) {
        switch lane {
        case .read: isReading = false
        case .write: isWriting = false
        }
    }

    /// Keeps an answer that is not the one waited for: one of the other lane, or the end of the stream.
    private mutating func file(_ reply: consuming StreamReply) {
        switch reply.kind.lane {
        case .read?: earlyRead = .some(reply)
        case .write?: earlyWrite = .some(reply)
        case nil: isBroken = true
        }
    }

    /// Keeps a page that came back for the next read.
    private mutating func keep(_ page: consuming PageBuffer?) {
        if let page {
            spare = .some(page)
        }
    }
}
