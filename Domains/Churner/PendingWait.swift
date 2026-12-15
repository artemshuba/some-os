import Store
import SwiftOS

/// A wait for room that is given up: the storage domain answers it all the same, and nobody hears.
struct PendingWait {
    /// The collection of the client that waits.
    let shelf: Shelf

    /// What it waits with.
    let ticket: SpaceTicket

    /// Waits in a task that is cancelled before it starts to wait for the answer; returns whether it gave up.
    func runCancelled() async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.cancelAll()
            group.addTask {
                do throws(StoreError) {
                    _ = try await shelf.hasRoom(after: ticket)
                    return false
                } catch {
                    return error == .cancelled
                }
            }

            return await group.next() ?? false
        }
    }

    /// Waits in one task while this one opens a snapshot, whose request comes to the storage domain after;
    /// returns whether that was answered first. The storage domain must serve a client that waits.
    func isServedMeanwhile() async -> Bool {
        let order = AnswerOrder()

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                _ = try? await shelf.hasRoom(after: ticket)
                await order.noteRoom()
            }

            group.addTask {
                _ = try? await shelf.store.snapshot()
                await order.noteSnapshot()
            }
        }

        return await order.wasSnapshotFirst
    }
}
