import StoreFormat
import SwiftOS

/// What ``Snapshot`` and ``Transaction`` share: asking on an open session, and reading values through
/// it.
///
/// Each request carries the only sender of an answer channel of its own: a storage domain that ends,
/// or drops the request, closes it, and the client finds out instead of waiting for ever.
struct Session: ~Copyable, Sendable {
    /// How many answers each request's answer channel holds: its one.
    static let answerCapacity = 1

    /// Where the session's requests go.
    let requests: Sender<SessionRequest>

    /// The session whose requests go to `requests`.
    init(_ requests: consuming Sender<SessionRequest>) {
        self.requests = requests
    }

    /// A buffer of `blockCount` blocks, each a page, from `allowance`.
    static func buffer(
        of blockCount: Int,
        from allowance: borrowing PageAllowance
    ) throws(StoreError) -> PageBuffer {
        do throws(PageError) {
            return try allowance.take(pages: blockCount)
        } catch {
            throw .outOfResources
        }
    }

    /// Sends a request and returns its answer, when that is ``StoreResult/done``.
    ///
    /// - Throws: The refusal the answer gives, what the channels say, and `unanswered`, when it is given,
    ///   in place of what they say once the request was sent.
    func ask(
        _ operation: SessionOperation,
        name: StoreName? = nil,
        newName: StoreName? = nil,
        digest: Digest? = nil,
        revision: UInt64? = nil,
        run: ByteRun? = nil,
        buffer: consuming PageBuffer? = nil,
        unanswered: StoreError? = nil
    ) async throws(StoreError) -> SessionReply {
        let answers = try Self.makeAnswers()
        try await send(
            SessionRequest(
                operation, name: name, newName: newName, digest: digest, revision: revision, run: run, buffer: buffer,
                replyingOn: answers.first))

        let reply: SessionReply

        do throws(ChannelError) {
            reply = try await answers.second.receive()
        } catch {
            throw unanswered ?? StoreError(error)
        }

        if let refusal = StoreError(reply.result, waitingWith: reply.ticket) {
            throw refusal
        }

        return reply
    }

    /// The value the entry of `key` stands for, read into pages of `allowance`; nil when there is no such
    /// entry.
    func value<Value: StoredValue>(
        of key: Key<Value>,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value? {
        let found = try await ask(.find, name: key.name)

        guard let digest = found.digest else {
            return nil
        }

        return try await value(at: digest, blockCount: found.blockCount, using: allowance)
    }

    /// The value in the object `object`, read into pages of `allowance`.
    func value<Value: StoredValue>(
        of object: ObjectID<Value>,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value {
        let found = try await ask(.measure, digest: object.digest)
        return try await value(at: object.digest, blockCount: found.blockCount, using: allowance)
    }

    /// How many bytes the large value of `key` has; nil when there is none.
    func length(of key: LargeKey) async throws(StoreError) -> UInt64? {
        try await ask(.length, name: key.name).byteCount
    }

    /// The `count` bytes of the large value of `key` from `offset` on, or as many as it has, read into pages of
    /// `allowance`.
    func bytes(
        of key: LargeKey,
        at offset: UInt64,
        count: Int,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> LargeBytes {
        guard count >= 0, count <= LargeKey.maximumTransferByteCount else {
            throw .outOfRange
        }

        let buffer = try Self.buffer(of: max(1, StoreGeometry.blockCount(for: count)), from: allowance)
        var reply = try await ask(.readRun, name: key.name, run: ByteRun(at: offset, count: count), buffer: buffer)

        guard let filled = reply.buffer.take(), let found = reply.byteCount, found <= UInt64(count) else {
            throw .damaged
        }

        return LargeBytes(Int(found), in: filled)
    }

    /// A channel for the one answer to one request.
    private static func makeAnswers() throws(StoreError) -> Pair<Sender<SessionReply>, Receiver<SessionReply>> {
        do throws(ChannelError) {
            return try makeChannel(of: SessionReply.self, capacity: answerCapacity)
        } catch {
            throw StoreError(error)
        }
    }

    /// Sends `request` on the session. When this throws, the storage domain never saw it.
    private func send(_ request: consuming SessionRequest) async throws(StoreError) {
        do throws(ChannelError) {
            try await requests.send(request)
        } catch {
            throw StoreError(error)
        }
    }

    /// The value in the object of `digest`, which takes `blockCount` blocks.
    private func value<Value: StoredValue>(
        at digest: Digest,
        blockCount: Int,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value {
        let buffer = try Self.buffer(of: blockCount, from: allowance)
        var reply = try await ask(.read, digest: digest, buffer: buffer)

        guard let filled = reply.buffer.take() else {
            throw .damaged
        }

        do {
            return try filled.withBytes { bytes throws(ObjectError) in
                try ObjectContents(in: bytes).decoded(as: Value.self)
            }
        } catch {
            throw StoreError(error)
        }
    }
}
