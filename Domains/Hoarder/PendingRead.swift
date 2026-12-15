import Store
import SwiftOS

/// A snapshot dropped with a read on its way: the storage domain is still busy with the session when its
/// client has let it go.
actor PendingRead {
    /// The snapshot; nil once its read started.
    private var snapshot: Snapshot?

    /// The pages it would read into.
    private let allowance: PageAllowance

    /// The read through `snapshot`, with pages of `allowance`.
    init(_ snapshot: consuming Snapshot, using allowance: consuming PageAllowance) {
        self.snapshot = consume snapshot
        self.allowance = allowance
    }

    /// Reads `key` in a task that is cancelled before it starts to wait for an answer, and drops the
    /// snapshot.
    func runCancelled(_ key: Key<Note>) async {
        await withTaskGroup(of: Void.self) { group in
            group.cancelAll()
            group.addTask { await self.read(key) }
        }
    }

    /// Reads `key`, and drops the snapshot whatever comes of it.
    private func read(_ key: Key<Note>) async {
        guard let snapshot = snapshot.take() else {
            return
        }

        _ = try? await snapshot.read(key, using: allowance)
    }
}
