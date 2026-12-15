/// Faults on purpose where the kernel asked this life to, in its first commit.
///
/// An actor: the medium and the log's keeper both tell it how far a commit came. A store's format goes
/// through the same steps as a commit, so it counts only what comes after a commit began.
actor CommitWatch {
    /// Where to fault; nil to never do.
    private let fault: StorageFault?

    /// Whether a commit began.
    private var isWatching = false

    /// The watch that faults at `fault`.
    init(for fault: StorageFault?) {
        self.fault = fault
    }

    /// Notes that a commit begins.
    func begin() {
        isWatching = true
    }

    /// Notes that the commit came to `point`; does not return when that is where to fault.
    func reach(_ point: StorageFault) {
        guard isWatching, point == fault else {
            return
        }

        preconditionFailure("deliberate fault in a commit")
    }
}
