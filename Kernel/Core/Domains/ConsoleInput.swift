import Support

/// The way a console's input reaches a box: a bounded buffer the console's owner fills, a line at a
/// time, and the box's thread empties.
///
/// The box reads it through a slot of its own kind, which cannot write; the owner never waits here, and
/// the box's thread waits when there is nothing, until a line comes, the input is closed, or the box is
/// stopped (``interruptReader()``).
///
/// A class: the slot and the console's owner share one input.
///
/// - Context: Thread, both sides.
final class ConsoleInput {
    /// How many bytes wait at most: room for one line of the console's editor with its line feed.
    private static let capacity = 128

    private var state = ConsoleInputState<KernelThread>(capacity: ConsoleInput.capacity)

    /// Whether the box waits for a line, so that the owner may deliver the next one.
    var isWanted: Bool { state.isWanted }

    // MARK: - The console's owner

    /// Delivers `line` whole. Returns false, with nothing delivered, when it does not fit or will not be
    /// read.
    func deliver(_ line: [UInt8]) -> Bool {
        guard let readers = state.deliver(line) else {
            return false
        }

        Self.wake(readers)
        return true
    }

    /// Tells the box that a line was too long to deliver.
    func discardLine() {
        Self.wake(state.discardLine())
    }

    /// Ends the input after what was delivered. Closing it again does nothing.
    func close() {
        Self.wake(state.close())
    }

    // MARK: - The box

    /// Takes up to `limit` bytes, waiting while there are none; nil when `shouldStop` says so instead.
    /// Calls `whileWaiting` with true right before each wait and with false right after it.
    func read(
        upTo limit: Int,
        stoppingWhen shouldStop: () -> Bool,
        whileWaiting: (Bool) -> Void
    ) -> ConsoleInputState<KernelThread>.Outcome? {
        while !shouldStop() {
            let outcome = state.take(upTo: limit)

            guard case .empty = outcome else {
                return outcome
            }

            // Both check the context before anything changes. Nothing between the look above and the
            // registration yields, so no delivery can be missed.
            let reader = Scheduler.current
            Scheduler.requireMaySwitch()
            state.waitForBytes(reader)
            whileWaiting(true)
            Scheduler.block()
            whileWaiting(false)
        }

        return nil
    }

    /// Lets every reader check whether to stop.
    func interruptReader() {
        Self.wake(state.interruptReaders())
    }

    /// Counts one more slot that reaches the input.
    func openReader() {
        state.openReader()
    }

    /// Counts one slot fewer. With the last one gone, what was not read is dropped.
    func closeReader() {
        state.closeReader()
    }

    /// Makes each of `readers` ready to run.
    private static func wake(_ readers: [KernelThread]) {
        for reader in readers {
            Scheduler.makeReady(reader)
        }
    }
}
