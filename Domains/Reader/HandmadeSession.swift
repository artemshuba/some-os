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
        guard let answers = try? makeChannel(of: StoreReply.self, capacity: 1),
            (try? await store.send(StoreRequest(.read, replyingOn: answers.first))) != nil,
            var reply = try? await answers.second.receive(), let requests = reply.session.take()
        else {
            return nil
        }

        self.requests = requests
    }

    /// Asks for `operation`, and returns how it went; nil when no answer came.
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

        guard (try? await requests.send(request)) != nil, let reply = try? await answers.second.receive() else {
            return nil
        }

        return reply.result
    }
}
