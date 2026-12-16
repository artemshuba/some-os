import Store
import StoreFormat
import SwiftOS

/// The inspector's right at one life of the storage domain.
///
/// A class, since a task's closure cannot take a capability with it: it holds one that does.
final class Inspection: Sendable {
    /// The right.
    private let inspector: StoreInspector

    /// The inspection by the right that `requests` is.
    init(_ requests: consuming Sender<InspectionRequest>) {
        inspector = StoreInspector(requests)
    }

    /// Has the whole store read, as often as it takes until making room does not end that early. Returns what was
    /// found, and how many scrubs before that one came to no end.
    func scrub() async throws(StoreError) -> (report: ScrubReport, endedCount: Int) {
        var endedCount = 0

        while true {
            let report = try await inspector.scrub()

            if report.isComplete {
                return (report, endedCount)
            }

            endedCount += 1
        }
    }

    /// Asks for a scrub in a task that is cancelled before it starts to wait, and returns whether it gave up.
    func giveUp() async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.cancelAll()
            group.addTask { await self.isCancelled() }
            return await group.next() ?? false
        }
    }

    /// Asks for a scrub, and returns whether that was cancelled.
    private func isCancelled() async -> Bool {
        do throws(StoreError) {
            _ = try await inspector.scrub()
            return false
        } catch {
            return error == .cancelled
        }
    }
}
