/// Why a store did not do what a trace asked of it.
public enum TraceInterruption: Error, Sendable {
    /// There was no room for it. Nothing was changed, and a commit ended its transaction.
    case noRoom

    /// It failed, and nothing was changed. A commit ended its transaction.
    case failed

    /// The store is gone and every session with it. A commit that was under way may have been done or not.
    case lost

    /// The power went and came back, and every session is over. `lacksLastStep` says that it went before the last
    /// step was answered, so what that committed may be there or not.
    case lostPower(lacksLastStep: Bool)

    /// The store does not do what it should, as the text says.
    case wrong(String)
}
