/// A supervisor's bookkeeping: whether it was asked to stop its domain, and what to do when a life of the
/// domain ends, without the starting and the joining.
///
/// - Context: Thread, one caller at a time. The state allocates, as arrays do.
public struct SupervisionState {
    /// What a supervisor does once a life has ended.
    public enum NextStep: Equatable {
        /// Starts the next life.
        case startNextLife

        /// Lets the domain go: the life finished, or never started, or the domain was to stop.
        case letGo

        /// Lets the domain go though a fault ended the life: the budget allows no more restarts.
        case giveUp
    }

    /// Whether the supervisor was asked to stop the domain, which then gets no other life.
    private var isStopping = false

    /// The restarts it may still make.
    private var budget: RestartBudget

    /// The state of a supervisor that restarts within `budget`.
    public init(budget: RestartBudget) {
        self.budget = budget
    }

    /// Records that the supervisor was asked to stop the domain, for good.
    public mutating func askToStop() {
        isStopping = true
    }

    /// What to do after a life that ended at `tick`, by a fault in its code or otherwise. A restart is
    /// counted against the budget; a fault after a stop was asked is not.
    public mutating func nextStep(afterFault isFault: Bool, atTick tick: UInt64) -> NextStep {
        guard isFault, !isStopping else {
            return .letGo
        }

        return budget.allowsRestart(atTick: tick) ? .startNextLife : .giveUp
    }
}
