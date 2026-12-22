/// Faults on purpose where the kernel asked this life to, in one of its commits, while it makes room or for a
/// client that reads.
///
/// An actor: the medium and the store's keeper both tell it how far a commit came. A store's format goes
/// through the same steps as a commit, so it counts only what comes after a commit began.
actor CommitWatch {
    /// Where to fault; nil to never do.
    private let fault: StorageFault?

    /// How many commits began.
    private var commitCount = 0

    /// How many steps of making room were begun.
    private var turnCount = 0

    /// How many runs of large values were asked for.
    private var readCount = 0

    /// The watch that faults at `fault`.
    init(for fault: StorageFault?) {
        self.fault = fault
    }

    /// Notes that a commit begins.
    func begin() {
        commitCount += 1
    }

    /// Notes that a step of making room begins, for which a client waits when `isAwaited` is true; does not
    /// return when that is the one to fault in.
    func takeTurn(isAwaited: Bool) {
        turnCount += 1

        if fault == .makingRoom(turn: turnCount) || isAwaited && fault == .whileAwaited {
            preconditionFailure("deliberate fault while making room")
        }
    }

    /// Notes that a client asks for a run of a large value; does not return when that is the one to fault for.
    func beginReading() {
        readCount += 1

        if fault == .reading(count: readCount) {
            preconditionFailure("deliberate fault while reading a large value")
        }
    }

    /// Notes that the commit came to `point`; does not return when that is where to fault.
    func reach(_ point: CommitPoint) {
        guard fault == .committing(point, commit: commitCount) else {
            return
        }

        preconditionFailure("deliberate fault in a commit")
    }
}
