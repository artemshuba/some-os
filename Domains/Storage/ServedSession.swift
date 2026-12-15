import Store
import StoreFormat
import SwiftOS

/// A session that was just opened, for the task that serves it.
///
/// A class, as ``ServedClient``.
final class ServedSession: Sendable {
    /// The session's requests.
    let requests: Receiver<SessionRequest>

    /// What the session starts from.
    let start: SessionState

    /// The session whose requests come on `requests` and that starts from `start`.
    init(_ requests: consuming Receiver<SessionRequest>, from start: SessionState) {
        self.requests = requests
        self.start = start
    }
}
