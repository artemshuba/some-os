import Store
import StoreFormat
import SwiftOS

/// The storage domain's work: the clients it serves, the sessions they opened, and what each may do.
///
/// Each client and each session has a task of its own, all of them on this actor, which keeps the
/// count of sessions and the collections being written. The store itself is the sessions' to use in
/// turn (``SharedLog``).
actor StorageService {
    /// The most sessions at once: what they cost in memory and capabilities is bounded.
    private static let maximumSessionCount = 4

    /// How many requests a session's channel holds: a client waits for each answer.
    private static let sessionRequestCapacity = 1

    /// The store.
    private let log: SharedLog

    /// Where the domain's main task hears of endings.
    private let endings: Sender<StorageEnding>

    /// The open transaction of each collection that has one: nil in it until its client was answered.
    private var writers: [StoreName: ServedSession?] = [:]

    /// The open sessions whose clients were answered.
    private var sessions: [ServedSession] = []

    /// How many sessions are being opened.
    private var openingCount = 0

    /// The tasks waiting for a session to be over, or to have been opened.
    private var turnstile = Turnstile()

    /// The service of `log`, which says on `endings` when a client has left or the store has ended.
    init(of log: SharedLog, endings: consuming Sender<StorageEnding>) {
        self.log = log
        self.endings = endings
    }

    // MARK: - Clients

    /// Serves `served` until it lets its right go and every session it opened has ended.
    func serve(_ served: ServedClient) async {
        await withDiscardingTaskGroup { group in
            while let request = try? await served.client.requests.receive() {
                if let session = await open(request, for: served.client) {
                    group.addTask { await self.serve(session) }
                }
            }
        }

        try? await endings.send(.clientLeft)
    }

    /// Answers `request` of `client`, and returns the session it opened; nil when it was refused.
    private func open(_ request: borrowing StoreRequest, for client: borrowing StoreClient) async -> ServedSession? {
        let isWriting = request.access == .write

        // A transaction starts from the newest revision: its base says so, and a client relies on it.
        guard !isWriting || request.revision == nil else {
            try? await request.reply.send(StoreReply(refusing: .refused))
            return nil
        }

        if let refusal = await claimSession(for: client, isWriting: isWriting) {
            try? await request.reply.send(StoreReply(refusing: refusal))
            return nil
        }

        var refusal = StoreResult.unavailable

        do throws(StoreFailure) {
            let opened = try await log.collection(client.collection, revision: request.revision)
            let state = SessionState(
                collection: client.collection, entries: opened?.entries ?? Directory(), isWriting: isWriting)

            if let channel = try? makeChannel(of: SessionRequest.self, capacity: Self.sessionRequestCapacity) {
                let session = ServedSession(channel.second, from: state)

                // When the client is gone, the channel closes with this answer, and the session ends.
                try? await request.reply.send(StoreReply(openedOn: opened?.revision ?? 0, channel.first))

                finishOpening(session, isWriting: isWriting)
                return session
            }
        } catch {
            refusal = StoreResult(error)
        }

        openingCount -= 1
        endWriting(of: isWriting ? client.collection : nil)
        try? await request.reply.send(StoreReply(refusing: refusal))
        return nil
    }

    /// Counts a new session of `client` as being opened, and its transaction when `isWriting` is true;
    /// returns why it may not have one, and counts nothing then.
    ///
    /// What is in its way only until a client's dropped session ends is waited for. So a client that
    /// dropped a session never finds it in its own way, and one whose commit has an unknown outcome
    /// learns it from the next transaction's base.
    private func claimSession(for client: borrowing StoreClient, isWriting: Bool) async -> StoreResult? {
        guard client.canWrite || !isWriting else {
            return .readOnly
        }

        while true {
            if isWriting, let writer = writers[client.collection] {
                if let writer, !writer.requests.isAbandoned {
                    return .busy
                }
            } else if sessions.count + openingCount < Self.maximumSessionCount {
                break
            } else if !sessions.contains(where: { $0.requests.isAbandoned }) {
                return .tooMany
            }

            guard let barrier = try? turnstile.join(), await Turnstile.wait(for: barrier) else {
                return .unavailable
            }
        }

        openingCount += 1

        if isWriting {
            writers[client.collection] = .some(nil)
        }

        return nil
    }

    /// Notes that the client of `session` was answered: it is open, a transaction when `isWriting` is
    /// true.
    private func finishOpening(_ session: ServedSession, isWriting: Bool) {
        openingCount -= 1
        sessions.append(session)

        if isWriting {
            writers[session.start.collection] = .some(session)
        }

        turnstile.wakeAll()
    }

    /// Notes that the transaction on `collection` is over, when there is one, and wakes who waits for
    /// that or for a session's end.
    private func endWriting(of collection: StoreName?) {
        if let collection {
            writers[collection] = nil
        }

        turnstile.wakeAll()
    }

    // MARK: - Sessions

    /// Serves `session` until its client lets it go, which aborts a transaction that was not committed.
    private func serve(_ session: ServedSession) async {
        var state = session.start

        while var request = try? await session.requests.receive() {
            guard let reply = await answer(&request, &state) else {
                break
            }

            try? await request.reply.send(reply)
        }

        sessions.removeAll { $0 === session }
        endWriting(of: state.isWriting ? state.collection : nil)
    }

    /// Does what `request` asks of the session `state` and returns the answer; nil when the store ended,
    /// and the client must find its answer missing.
    private func answer(_ request: inout SessionRequest, _ state: inout SessionState) async -> SessionReply? {
        do throws(StoreFailure) {
            switch request.operation {
            case .find:
                return try await find(request.name, &state)
            case .measure:
                return try await measure(request.digest, state)
            case .read:
                return try await read(request.digest, into: request.buffer.take(), &state)
            case .put:
                return try await put(request.buffer.take(), &state)
            case .set:
                return set(request.name, to: request.digest, &state)
            case .remove:
                return remove(request.name, &state)
            case .restore:
                return try await restore(request.revision, &state)
            case .commit:
                return try await commit(&state)
            }
        } catch {
            guard error != .ended else {
                try? await endings.send(.storeEnded)
                return nil
            }

            return SessionReply(StoreResult(error))
        }
    }

    /// The object the entry `name` stands for, which the session has now been shown.
    private func find(_ name: StoreName?, _ state: inout SessionState) async throws(StoreFailure) -> SessionReply {
        guard let name else {
            return SessionReply(.refused)
        }

        guard let digest = state.entries[name] else {
            return SessionReply(.done)
        }

        guard state.admit(digest) else {
            return SessionReply(.tooMany)
        }

        return try await measure(digest, state)
    }

    /// How large the object of `digest` is, if the session was shown it.
    private func measure(_ digest: Digest?, _ state: SessionState) async throws(StoreFailure) -> SessionReply {
        guard let digest else {
            return SessionReply(.refused)
        }

        guard state.reached(digest) else {
            return SessionReply(.notReached)
        }

        guard let blockCount = try await log.blockCount(of: digest) else {
            return SessionReply(.notReached)
        }

        return SessionReply(.done, digest: digest, blockCount: blockCount)
    }

    /// Reads the object of `digest` into `pages`, if the session was shown it. It has then been shown the
    /// object's links too.
    private func read(
        _ digest: Digest?, into pages: consuming PageBuffer?, _ state: inout SessionState
    ) async throws(StoreFailure) -> SessionReply {
        guard let digest, let pages = pages.take() else {
            return SessionReply(.refused)
        }

        let measured = try await measure(digest, state)

        guard measured.result == .done else {
            return SessionReply(measured.result)
        }

        let buffer = DiskBuffer(pages)

        guard buffer.blockCount == measured.blockCount else {
            return SessionReply(.refused)
        }

        let filled = try await log.read(digest, into: buffer)

        guard let links = filled.withBytes({ Self.links(in: $0) }) else {
            return SessionReply(.damaged)
        }

        guard links.allSatisfy({ state.admit($0) }) else {
            return SessionReply(.tooMany)
        }

        return SessionReply(.done, digest: digest, giving: filled.takePages())
    }

    /// Stores the object in `pages`, for a transaction that was shown every object it links to. The
    /// session has then been shown it.
    private func put(
        _ pages: consuming PageBuffer?, _ state: inout SessionState
    ) async throws(StoreFailure) -> SessionReply {
        guard state.isWriting else {
            return SessionReply(.readOnly)
        }

        guard let pages = pages.take() else {
            return SessionReply(.refused)
        }

        let buffer = DiskBuffer(pages)

        guard let links = buffer.withBytes({ Self.links(in: $0, refusingTheStoresOwn: true) }) else {
            return SessionReply(.refused)
        }

        // Without this a client could store an object that links to a digest it guessed, read it, and so
        // be shown what it guessed.
        guard links.allSatisfy({ state.reached($0) }) else {
            return SessionReply(.notReached)
        }

        let appended = try await log.append(buffer)

        guard state.admit(appended.digest) else {
            return SessionReply(.tooMany)
        }

        return SessionReply(.done, digest: appended.digest, giving: appended.takeBuffer().takePages())
    }

    /// Has the entry `name` stand for the object of `digest`, if the transaction was shown it.
    private func set(_ name: StoreName?, to digest: Digest?, _ state: inout SessionState) -> SessionReply {
        guard state.isWriting else {
            return SessionReply(.readOnly)
        }

        guard let name, let digest else {
            return SessionReply(.refused)
        }

        guard state.reached(digest) else {
            return SessionReply(.notReached)
        }

        return SessionReply(state.set(name, to: digest) ? .done : .tooMany)
    }

    /// Removes the entry `name`.
    private func remove(_ name: StoreName?, _ state: inout SessionState) -> SessionReply {
        guard state.isWriting else {
            return SessionReply(.readOnly)
        }

        guard let name else {
            return SessionReply(.refused)
        }

        state.remove(name)
        return SessionReply(.done)
    }

    /// Has the transaction's entries be those of `revision`. It is shown none of their objects by that.
    private func restore(_ revision: UInt64?, _ state: inout SessionState) async throws(StoreFailure) -> SessionReply {
        guard state.isWriting else {
            return SessionReply(.readOnly)
        }

        guard let revision else {
            return SessionReply(.refused)
        }

        state.restore(try await log.collection(state.collection, revision: revision)?.entries ?? Directory())
        return SessionReply(.done)
    }

    /// Makes the transaction's entries the collection's next revision; the session reads it from then on.
    ///
    /// - Throws: ``StoreFailure/ended`` when nobody knows whether it was done.
    private func commit(_ state: inout SessionState) async throws(StoreFailure) -> SessionReply {
        guard state.isWriting else {
            return SessionReply(.readOnly)
        }

        let committed = try await log.commit(state.entries, to: state.collection)
        state.finishWriting()
        endWriting(of: state.collection)
        return SessionReply(.done, revision: committed.revision)
    }

    /// The links of the object at the start of `bytes`; nil when there is none, or, with
    /// `refusingTheStoresOwn`, when its schema has a name of the store's own.
    private static func links(in bytes: Span<UInt8>, refusingTheStoresOwn: Bool = false) -> [Digest]? {
        guard let header = try? ObjectHeader(in: bytes), header.objectByteCount <= bytes.count,
            !(refusingTheStoresOwn && header.schema.name.belongsToTheStore)
        else {
            return nil
        }

        return (0..<header.linkCount).map { header.link($0, in: bytes) }
    }
}
