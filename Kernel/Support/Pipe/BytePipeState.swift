/// A pipe's bookkeeping: the bytes one program left for another, who is at each end, and those that wait
/// there, without the waiting.
///
/// The pipe knows nothing of lines: what was written can be read at once, in order, as much at a time as the
/// reader likes. The buffer is allocated once and never grows. An end is gone once everyone who was at it
/// has left. With the writing end gone, the reader gets what is left and then the end of its input; with the
/// reading end gone, what is left is dropped and nothing more is taken. An end nobody reached yet is not gone.
///
/// Whoever finds nothing to do registers to wait. Each change hands back everyone who waits at the other end,
/// to be woken. Nobody changes the pipe between a look that found nothing and the registration.
///
/// - Context: Thread, one caller at a time. Making the state and reading allocate, as arrays do.
public struct BytePipeState<Waiter> {
    /// What a reader gets.
    public enum Reading: Equatable, Sendable {
        /// The next bytes, at least one.
        case bytes([UInt8])

        /// Nothing yet: the reader waits.
        case empty

        /// Nothing, now or ever again: the writing end is gone, and every byte was taken.
        case ended
    }

    /// Who holds one end of the pipe, and who waits there.
    private struct End {
        /// How many hold it.
        private var holderCount = 0

        /// Whether anyone ever held it.
        private var wasHeld = false

        /// Those who wait, first to wait first.
        private var waiters: [Waiter] = []

        /// Whether everyone who held it has left. For good: nobody can take it again.
        var isGone: Bool { wasHeld && holderCount == 0 }

        mutating func open() {
            precondition(!isGone, "an end of a pipe was opened after it was gone")
            holderCount += 1
            wasHeld = true
        }

        mutating func close() {
            precondition(holderCount > 0, "an end of a pipe was closed more often than opened")
            holderCount -= 1
        }

        mutating func wait(_ waiter: Waiter) {
            waiters.append(waiter)
        }

        mutating func takeWaiters() -> [Waiter] {
            defer { waiters.removeAll() }
            return waiters
        }
    }

    /// How many bytes wait at most.
    public let capacity: Int

    /// How many bytes wait to be read.
    public private(set) var byteCount = 0

    /// A ring: ``byteCount`` bytes from ``start`` on.
    private var ring: [UInt8]
    private var start = 0

    private var writingEnd = End()
    private var readingEnd = End()

    /// Whether the reading end is gone: nothing written from now on will be read.
    public var isReaderGone: Bool { readingEnd.isGone }

    /// A pipe nobody holds yet, with room for `capacity` bytes, at least one.
    public init(capacity: Int) {
        precondition(capacity > 0, "a pipe without room never carries a byte")
        self.capacity = capacity
        ring = [UInt8](repeating: 0, count: capacity)
    }

    // MARK: - Writing

    /// Adds the bytes of `chunk` from `offset` on, as many as there is room for; returns how many, and the
    /// readers to wake. Adds nothing once the reading end is gone.
    public mutating func write(_ chunk: Span<UInt8>, from offset: Int) -> (count: Int, waking: [Waiter]) {
        guard !isReaderGone else {
            return (0, [])
        }

        let count = min(chunk.count - offset, capacity - byteCount)

        for index in 0..<count {
            ring[(start + byteCount + index) % capacity] = chunk[offset + index]
        }

        byteCount += count
        return (count, count > 0 ? readingEnd.takeWaiters() : [])
    }

    /// Registers `writer`, whose bytes did not all fit.
    public mutating func waitForRoom(_ writer: Waiter) {
        writingEnd.wait(writer)
    }

    /// Hands back every waiting writer, for each to look whether it is to stop.
    public mutating func interruptWriters() -> [Waiter] {
        writingEnd.takeWaiters()
    }

    // MARK: - Reading

    /// Takes up to `limit` bytes, or says why there are none; with it, the writers to wake.
    ///
    /// - Precondition: `limit` is at least 1.
    public mutating func read(upTo limit: Int) -> (reading: Reading, waking: [Waiter]) {
        precondition(limit > 0, "a read of nothing takes nothing")

        guard byteCount > 0 else {
            return (writingEnd.isGone ? .ended : .empty, [])
        }

        let count = min(limit, byteCount)
        let bytes = (0..<count).map { ring[(start + $0) % capacity] }
        start = (start + count) % capacity
        byteCount -= count
        return (.bytes(bytes), writingEnd.takeWaiters())
    }

    /// Registers `reader`, which found nothing.
    public mutating func waitForBytes(_ reader: Waiter) {
        readingEnd.wait(reader)
    }

    /// Hands back every waiting reader, for each to look whether it is to stop.
    public mutating func interruptReaders() -> [Waiter] {
        readingEnd.takeWaiters()
    }

    // MARK: - The ends

    /// Counts one more holder of the writing end.
    ///
    /// - Precondition: the end is not gone.
    public mutating func openWriter() {
        writingEnd.open()
    }

    /// Counts one holder of the writing end fewer. Hands back the readers to wake when it was the last:
    /// nothing more will come.
    public mutating func closeWriter() -> [Waiter] {
        writingEnd.close()
        return writingEnd.isGone ? readingEnd.takeWaiters() : []
    }

    /// Counts one more holder of the reading end.
    ///
    /// - Precondition: the end is not gone.
    public mutating func openReader() {
        readingEnd.open()
    }

    /// Counts one holder of the reading end fewer. When it was the last, drops the bytes nobody will read
    /// and hands back the writers to wake: there will never be room for them.
    public mutating func closeReader() -> [Waiter] {
        readingEnd.close()

        guard readingEnd.isGone else {
            return []
        }

        byteCount = 0
        return writingEnd.takeWaiters()
    }
}
