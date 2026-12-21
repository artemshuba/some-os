import Support

/// The way one box's output becomes another's input: a bounded buffer that the writer's thread fills and the
/// reader's empties.
///
/// Each end is a slot of its own kind, so a box that holds one can do nothing with the other. Whoever makes the
/// pipe hands out its ends and has no further part in it. A box's end closes its slot, whichever way it
/// ended, and that is how the other end learns of it: the reader gets what is left and then the end of
/// its input, and the writer is told that nobody reads any more.
///
/// A box that waits at one end is woken by every change at the other, and by its own stop
/// (``interruptWriter()``, ``interruptReader()``).
///
/// A class: the slots of both ends share one pipe.
///
/// - Context: Thread, both ends.
final class BytePipe {
    /// How many bytes wait at most: one full buffer of a program's runtime (`OUTPUT_BUFFER_SIZE`).
    static let capacity = 1024

    private var state = BytePipeState<KernelThread>(capacity: BytePipe.capacity)

    /// Whether a write found the reader gone and was cut short for it: the writer was told that nobody
    /// reads any more.
    private(set) var hasRefusedAWrite = false

    // MARK: - Writing

    /// Adds the bytes of `chunk`, waiting for the reader whenever the buffer is full; returns how many it
    /// added. Fewer than all only when the reading end is gone, or when `shouldStop` says so. It is asked
    /// before any byte goes in, so a writer stopped while it waited adds nothing to the room it wakes to.
    func write(_ chunk: Span<UInt8>, stoppingWhen shouldStop: () -> Bool) -> Int {
        var writtenCount = 0

        while !shouldStop() {
            let step = state.write(chunk, from: writtenCount)
            writtenCount += step.count
            Self.wake(step.waking)

            guard writtenCount < chunk.count, !state.isReaderGone else {
                hasRefusedAWrite = hasRefusedAWrite || (writtenCount < chunk.count && state.isReaderGone)
                return writtenCount
            }

            // Both check the context before anything changes. Nothing between the look above and the
            // registration yields, so neither room nor the reader's end can be missed.
            let writer = Scheduler.current
            Scheduler.requireMaySwitch()
            state.waitForRoom(writer)
            Scheduler.block()
        }

        return writtenCount
    }

    /// Lets every writer check whether to stop.
    func interruptWriter() {
        Self.wake(state.interruptWriters())
    }

    // MARK: - Reading

    /// Takes up to `limit` bytes, waiting while there are none; empty once the input has ended, and nil when
    /// `shouldStop` says so instead.
    func read(upTo limit: Int, stoppingWhen shouldStop: () -> Bool) -> [UInt8]? {
        while !shouldStop() {
            let step = state.read(upTo: limit)
            Self.wake(step.waking)

            switch step.reading {
            case .bytes(let bytes): return bytes
            case .ended: return []
            case .empty: break
            }

            // As in `write`: nothing yields between the look and the registration.
            let reader = Scheduler.current
            Scheduler.requireMaySwitch()
            state.waitForBytes(reader)
            Scheduler.block()
        }

        return nil
    }

    /// Lets every reader check whether to stop.
    func interruptReader() {
        Self.wake(state.interruptReaders())
    }

    // MARK: - The ends

    /// Counts one more slot that writes to the pipe.
    func openWriter() {
        state.openWriter()
    }

    /// Counts one slot fewer. With the last one gone, the reader gets what is left and then the end.
    func closeWriter() {
        Self.wake(state.closeWriter())
    }

    /// Counts one more slot that reads the pipe.
    func openReader() {
        state.openReader()
    }

    /// Counts one slot fewer. With the last one gone, what was not read is dropped, and so is every write.
    func closeReader() {
        Self.wake(state.closeReader())
    }

    /// Makes each of `threads` ready to run.
    private static func wake(_ threads: [KernelThread]) {
        for thread in threads {
            Scheduler.makeReady(thread)
        }
    }
}
