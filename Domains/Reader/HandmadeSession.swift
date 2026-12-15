import Store
import StoreFormat
import SwiftOS

/// A session asked by hand, message by message, as a program that does not keep to the protocol's API
/// could: it can ask a session that only reads for a change, which a `Snapshot` has no call for.
///
/// What it is refused is refused by the storage domain, not by the compiler.
struct HandmadeSession: ~Copyable {
    /// Where the session's requests go.
    private let requests: Sender<SessionRequest>

    /// A session to read the collection that `store` is the right to; nil when none was opened.
    init?(on store: borrowing Sender<StoreRequest>) async {
        guard var reply = await Self.open(.read, revision: nil, on: store), let requests = reply.session.take() else {
            return nil
        }

        self.requests = requests
    }

    /// Asks `store` for a session for `access` on `revision`, and returns the answer; nil when none came.
    static func open(
        _ access: StoreAccess, revision: UInt64?, on store: borrowing Sender<StoreRequest>
    ) async -> StoreReply? {
        guard let answers = try? makeChannel(of: StoreReply.self, capacity: 1) else {
            return nil
        }

        let request = StoreRequest(access, revision: revision, replyingOn: answers.first)

        guard (try? await store.send(request)) != nil else {
            return nil
        }

        return try? await answers.second.receive()
    }

    /// Asks for `operation`, and returns how it went; nil when no answer came, or a refusal gave the request's
    /// buffer back, with whatever the storage domain had in it.
    func ask(
        _ operation: SessionOperation,
        name: StoreName? = nil,
        digest: Digest? = nil,
        buffer: consuming PageBuffer? = nil
    ) async -> StoreResult? {
        guard let answers = try? makeChannel(of: SessionReply.self, capacity: 1) else {
            return nil
        }

        let request = SessionRequest(
            operation, name: name, digest: digest, buffer: buffer, replyingOn: answers.first)

        guard (try? await requests.send(request)) != nil, var reply = try? await answers.second.receive() else {
            return nil
        }

        let hasBuffer = reply.buffer.take() != nil
        return reply.result == .done || !hasBuffer ? reply.result : nil
    }
}
