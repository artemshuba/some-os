import Store
import SwiftOS

/// One collection of a trace, as each life of the storage domain serves it.
///
/// A class, as a list of collections cannot hold what is not copied.
final class ReplayedCollection {
    /// How often an older revision is looked for again that the storage domain let go before it was opened.
    private static let attemptCount = 8

    /// The right to it at the storage domain's present life; nil before the first.
    private var store: Store?

    /// Where the rights to it come from.
    private let rights: Receiver<Sender<StoreRequest>>

    /// The collection whose rights come from `rights`.
    init(_ rights: consuming Receiver<Sender<StoreRequest>>) {
        self.rights = rights
    }

    /// Takes the right to it at the storage domain's next life, and returns whether there is one.
    func takeNextRight() async -> Bool {
        store = nil

        guard let right = try? await rights.receive() else {
            return false
        }

        store = Store(right)
        return true
    }

    /// The newest revision before `limit`, or of all when that is nil, to read.
    ///
    /// - Throws: ``StoreError/closed`` as all here do when the storage domain is gone.
    func snapshot(before limit: UInt64?) async throws(StoreError) -> Snapshot {
        guard let limit else {
            guard let snapshot = try await store?.snapshot() else {
                throw .closed
            }

            return snapshot
        }

        for _ in 0..<Self.attemptCount {
            do throws(StoreError) {
                let revision = try await revision(before: limit)

                guard let snapshot = try await store?.snapshot(revision: revision) else {
                    throw .closed
                }

                return snapshot
            } catch .noSuchRevision {
                continue
            }
        }

        throw .noSuchRevision
    }

    /// A transaction on top of the newest revision.
    func begin() async throws(StoreError) -> Transaction {
        guard let transaction = try await store?.begin() else {
            throw .closed
        }

        return transaction
    }

    /// Has `transaction` go back to the newest revision before `limit`, and returns that one's number.
    func restore(_ transaction: inout Transaction?, before limit: UInt64) async throws(StoreError) -> UInt64 {
        for _ in 0..<Self.attemptCount {
            do throws(StoreError) {
                let revision = try await revision(before: limit)
                try await transaction?.restore(revision: revision)
                return revision
            } catch .noSuchRevision {
                continue
            }
        }

        throw .noSuchRevision
    }

    /// Waits until the storage domain is done making the room that `ticket` was given for.
    func wait(with ticket: SpaceTicket) async {
        // That there is still none, or that the storage domain is gone, the next request says, too.
        try? await store?.waitForSpace(ticket)
    }

    /// The number of the newest revision before `limit`; 0 when none is kept.
    private func revision(before limit: UInt64) async throws(StoreError) -> UInt64 {
        try await store?.revision(before: limit) ?? 0
    }
}
