/// Finds a short trace that goes wrong in one that does: it leaves steps out and has the rest happen again, for as long
/// as it may.
struct TraceShrinker {
    /// The shortest found so far that goes wrong.
    private(set) var shortest: TraceCase

    /// What was wrong in it.
    private(set) var failure: TraceCase.Failure

    /// When it has to stop.
    private let deadline: ContinuousClock.Instant

    /// Starts from `trace`, which went wrong as `failure` says, and stops after `duration`.
    init(_ trace: TraceCase, _ failure: TraceCase.Failure, for duration: Duration) {
        shortest = trace
        shortest.steps = Array(trace.steps.prefix(failure.stepCount))
        self.failure = failure
        deadline = .now + duration
    }

    /// Leaves out runs of steps, half of all first, then shorter ones, until no step can be missed.
    mutating func shrink() async {
        var count = max(1, shortest.steps.count / 2)

        while !shortest.steps.isEmpty, ContinuousClock.now < deadline {
            let isShorter = await leaveOut(count)

            guard count > 1 || isShorter else {
                return
            }

            count = isShorter && count == 1 ? 1 : max(1, count / 2)
        }
    }

    /// Tries to do without each run of `count` steps, the last ones first, and returns whether any could be missed.
    private mutating func leaveOut(_ count: Int) async -> Bool {
        var end = shortest.steps.count
        var isShorter = false

        while end > 0, ContinuousClock.now < deadline {
            let start = max(0, end - count)
            var trace = shortest
            trace.steps.removeSubrange(start..<end)

            do throws(TraceCase.Failure) {
                try await trace.play()
            } catch {
                trace.steps = Array(trace.steps.prefix(error.stepCount))
                shortest = trace
                failure = error
                isShorter = true
            }

            end = min(start, shortest.steps.count)
        }

        return isShorter
    }
}
