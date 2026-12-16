import Store
import StoreTrace
import SwiftOS

/// A client that does what a trace says: many small things in four sessions over four collections, each answer held
/// against a model of what the store should have, wherever the storage domain ends. The same runner drives the
/// store's library on the host, where far more happens to it (`make test-storage-trace`).
///
/// Only a kernel built with `SELFTEST_STORAGE_REPLAY` starts it, on an image that the library's tests wrote.
/// `Tests/Boot/check-store.py` holds the store against the revisions it says it left.
public enum Replayer: DomainProgram {
    public static let name: StaticString = "replayer"

    /// The pages of its allowance: one call's buffer to write from, and one to read into.
    public static let allowancePages = 48

    /// It keeps what each revision should hold.
    public static let heapPageCount = 512

    public static func run(_ grant: borrowing ReplayerGrant) async {
        guard let steps = await steps(of: grant) else {
            return await grant.console.write("found no trace \(grant.number)")
        }

        guard var runner = await runner(for: grant) else {
            return await grant.console.write("was given no store")
        }

        do throws(TraceInterruption) {
            for step in steps {
                try await runner.perform(step)
            }

            try await runner.finish()
        } catch {
            return await writeFailure(error, after: runner.tally, to: grant.console)
        }

        let tally = runner.tally
        await grant.console.write(
            "replayed trace \(grant.number): \(steps.count) steps, \(tally.commitCount) commits, \(tally.readCount) "
                + "reads, \(tally.refusalCount) without room, \(tally.lossCount) with the store lost")

        var revisions = ""

        for collection in 0..<TraceModel.collectionCount {
            revisions += " \(runner.model.newest(of: collection))"
        }

        await grant.console.write("left trace \(grant.number) at revisions\(revisions)")
    }

    /// The steps of the trace that `grant` says; nil when there is no such trace.
    private static func steps(of grant: borrowing ReplayerGrant) async -> [TraceStep]? {
        guard let right = try? await grant.traces.receive() else {
            return nil
        }

        do throws(StoreError) {
            let snapshot = try await Store(right).snapshot()
            return try await snapshot.read(StoredTrace.key(grant.number), using: grant.allowance)?.steps
        } catch {
            return nil
        }
    }

    /// What does the steps on the collections of `grant`; nil when it has not all of them.
    private static func runner(for grant: borrowing ReplayerGrant) async -> TraceRunner<ServedStore>? {
        var collections: [ReplayedCollection] = []

        while collections.count < TraceModel.collectionCount, let rights = try? await grant.collections.receive() {
            collections.append(ReplayedCollection(rights))
        }

        guard collections.count == TraceModel.collectionCount, let allowance = try? grant.allowance.duplicate() else {
            return nil
        }

        var store = ServedStore(collections, using: allowance)

        do throws(TraceInterruption) {
            try await store.reopen()
        } catch {
            return nil
        }

        return TraceRunner(on: store)
    }

    /// Writes to `console` that `interruption` came when what `tally` says was done.
    private static func writeFailure(
        _ interruption: TraceInterruption, after tally: TraceTally, to console: borrowing Console
    ) async {
        guard case .wrong(let text) = interruption else {
            return await console.write("ended at step \(tally.stepCount)")
        }

        await console.write("went wrong at step \(tally.stepCount): \(text)")
    }
}
