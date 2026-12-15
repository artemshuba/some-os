import Store
import StoreFormat
import SwiftOS

/// The storage domain's work: the clients it serves, the sessions they opened, and what each may do.
///
/// Each client and each session has a task of its own, all of them on this actor, which keeps the
/// count of sessions and the collections being written. What a session may do is ``SessionState``'s, and
/// the store itself is the sessions' to use in turn (``SharedStore``).
actor StorageService {
    /// The most sessions at once: what they cost in memory and capabilities is bounded.
    private static let maximumSessionCount = 4

    /// How many requests a session's channel holds: a client waits for each answer.
    private static let sessionRequestCapacity = 1

    /// The store.
    private let store: SharedStore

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

    /// The service of `store`, which says on `endings` when a client has left or the store has ended.
    init(of store: SharedStore, endings: consuming Sender<StorageEnding>) {
        self.store = store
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

    /// Answers `request` of `client`, and returns the session it opened; nil when it opened none.
    private func open(_ request: borrowing StoreRequest, for client: borrowing StoreClient) async -> ServedSession? {
        guard request.access != .revisionBefore else {
            try? await request.reply.send(await revision(before: request.revision, of: client.collection))
            return nil
        }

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
            let (revision, state) = try await start(request, for: client)

            if let channel = try? makeChannel(of: SessionRequest.self, capacity: Self.sessionRequestCapacity) {
                let session = ServedSession(channel.second, from: state)

                // When the client is gone, the channel closes with this answer, and the session ends.
                try? await request.reply.send(StoreReply(openedOn: revision, channel.first))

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

    /// The answer that names the newest revision of the collection `name` before `revision`.
    private func revision(before revision: UInt64?, of name: StoreName) async -> StoreReply {
        guard let revision else {
            return StoreReply(refusing: .refused)
        }

        do throws(StoreFailure) {
            return StoreReply(found: try await store.revision(before: revision, of: name))
        } catch {
            return StoreReply(refusing: StoreResult(error))
        }
    }

    /// The revision that the session `request` asks for is on, and the state it starts from.
    ///
    /// - Throws: ``StoreFailure/otherPolicy`` when `client` would write a collection that was made to keep its
    ///   history, and has the right to one that does not, or the other way round: its commit would fail.
    private func start(
        _ request: borrowing StoreRequest, for client: borrowing StoreClient
    ) async throws(StoreFailure) -> (revision: UInt64, state: SessionState) {
        let isWriting = request.access == .write

        if let revision = request.revision {
            let found = try await store.revision(revision, of: client.collection)
            return (revision, SessionState(on: found?.entries, for: client, isWriting: isWriting))
        }

        let head = try await store.head(of: client.collection)

        guard !isWriting || head.map({ $0.keepsHistory == client.keepsHistory }) ?? true else {
            throw .otherPolicy
        }

        return (head?.revision ?? 0, SessionState(on: head?.entries, for: client, isWriting: isWriting))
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
        let wasWriting = state.isWriting

        do throws(StoreFailure) {
            let reply = try await state.answer(&request, from: store)

            if wasWriting && !state.isWriting {
                endWriting(of: state.collection)
            }

            return reply
        } catch {
            guard error != .ended else {
                try? await endings.send(.storeEnded)
                return nil
            }

            return SessionReply(StoreResult(error))
        }
    }
}
