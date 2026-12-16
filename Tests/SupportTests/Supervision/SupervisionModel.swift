import Support

/// A supervisor and the lives of its domain: each ends by a fault or otherwise, and a stop may come at any time.
///
/// The model keeps every restart there was, and counts again each time.
struct SupervisionModel: StepModel {
    /// One thing that happens.
    enum Step {
        /// The supervisor is asked to stop the domain.
        case stop

        /// The life there is ends, some ticks after the last thing that happened.
        case end(byFault: Bool, afterTicks: UInt64)
    }

    private static let restartLimit = 3
    private static let windowTicks: UInt64 = 10

    /// The most ticks between two ends: so few that restarts fill the window often.
    private static let longestLife: UInt64 = 8

    /// The real bookkeeping.
    private var state = SupervisionState(budget: RestartBudget(limit: restartLimit, windowTicks: windowTicks))

    private var tick: UInt64 = 0

    /// The ticks of all restarts.
    private var restartTicks: [UInt64] = []

    private var isStopAsked = false

    /// Whether the supervisor let the domain go: nothing more happens.
    private var isLetGo = false

    init() {}

    static func randomStep(from random: inout SplitMix) -> Step {
        switch random.next() % 40 {
        case 0: .stop
        case 1: .end(byFault: false, afterTicks: random.next() % longestLife)
        default: .end(byFault: true, afterTicks: random.next() % longestLife)
        }
    }

    mutating func take(_ step: Step) -> String? {
        guard !isLetGo else {
            return nil
        }

        switch step {
        case .stop:
            isStopAsked = true
            state.askToStop()
            return nil

        case .end(let isFault, let ticks):
            tick += ticks
            let expected = expectedStep(afterFault: isFault)
            let next = state.nextStep(afterFault: isFault, atTick: tick)

            if next == .startNextLife {
                restartTicks.append(tick)
            } else {
                isLetGo = true
            }

            return next == expected ? nil : "\(next) in place of \(expected), a stop asked: \(isStopAsked)"
        }
    }

    func settle() -> String? { nil }

    private func expectedStep(afterFault isFault: Bool) -> SupervisionState.NextStep {
        if isStopAsked || !isFault {
            return .letGo
        }

        let recentCount = restartTicks.count { $0 + Self.windowTicks > tick }
        return recentCount < Self.restartLimit ? .startNextLife : .giveUp
    }
}
