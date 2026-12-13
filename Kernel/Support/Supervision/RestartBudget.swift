/// How often a supervisor may restart a child: at most a number of restarts within a window of
/// ticks, so a child that fails at once on every start is given up on, and one that fails now and
/// then is not.
public struct RestartBudget {
    /// The most restarts the window may hold.
    public let limit: Int

    /// How many ticks a restart counts against the budget for.
    public let windowTicks: UInt64

    /// The ticks of the restarts still in the window, oldest first.
    private var restartTicks: [UInt64] = []

    /// A budget of `limit` restarts in any `windowTicks` ticks.
    public init(limit: Int, windowTicks: UInt64) {
        self.limit = limit
        self.windowTicks = windowTicks
    }

    /// Whether a restart at `tick` stays within the budget; if it does, it is counted. `tick` never
    /// goes back.
    public mutating func allowsRestart(atTick tick: UInt64) -> Bool {
        restartTicks.removeAll { tick - $0 >= windowTicks }

        guard restartTicks.count < limit else {
            return false
        }

        restartTicks.append(tick)
        return true
    }
}
