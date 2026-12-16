import Store
import StoreFormat
import SwiftOS

/// Reading all of the store and checking it, one step at a time beside the sessions, as making room does.
extension SharedStore {
    /// Scrubs the store once, after the cycle or the scrub that is under way, and returns how that went. It ends
    /// early when nobody holds the other end of `wish` any more, and when room has to be made: the report then says
    /// that it is not complete. Nil when the store ended.
    func scrub(while wish: borrowing Receiver<Bool>) async -> InspectionReply? {
        var report = ScrubReport()

        do throws(StoreFailure) {
            try await waitForHousekeeping()
            isScrubbing = true

            defer {
                isScrubbing = false
                turnstile.wakeAll()
            }

            try await startScrub()

            while try await goOnScrubbing(while: wish, &report) {}

            return InspectionReply(.done, report)
        } catch {
            return error == .ended ? nil : InspectionReply(StoreResult(error), report)
        }
    }

    /// Waits until neither a cycle nor another scrub is under way.
    ///
    /// - Throws: What ``wait(for:)`` throws, as all here do that wait.
    private func waitForHousekeeping() async throws(StoreFailure) {
        while housekeeping.isUnderWay || isScrubbing {
            try await wait(for: try? turnstile.join())
        }
    }

    /// Has the engine begin a scrub, once no cycle is under way.
    ///
    /// - Throws: ``StoreFailure/medium`` when the task that makes room gave up in the middle of a cycle, which
    ///   nobody ends then.
    private func startScrub() async throws(StoreFailure) {
        while true {
            var engine = try await takeForHousekeeping()
            let hasBegun = engine.startScrubbing()
            let hasEnded = engine.hasEnded
            giveBackFromHousekeeping(engine)

            if hasBegun {
                return
            }

            guard !hasEnded else {
                throw .ended
            }

            guard housekeeping.isUnderWay else {
                throw .medium
            }

            while housekeeping.isUnderWay {
                try await wait(for: try? turnstile.join())
            }
        }
    }

    /// Takes the scrub on by one step, or ends it when `wish` is nobody's any more, and returns whether there is
    /// more to do. `report` is what it found so far.
    private func goOnScrubbing(
        while wish: borrowing Receiver<Bool>, _ report: inout ScrubReport
    ) async throws(StoreFailure) -> Bool {
        var engine = try await takeForHousekeeping()
        var failure: StoreFailure?
        var hasMore = false

        if wish.isAbandoned {
            engine.stopScrubbing()
        } else {
            do throws(StoreFailure) {
                hasMore = try await engine.goOnScrubbing()
            } catch {
                failure = error
            }
        }

        report = engine.scrubReport
        giveBackFromHousekeeping(engine)

        if let failure {
            throw failure
        }

        return hasMore
    }
}
