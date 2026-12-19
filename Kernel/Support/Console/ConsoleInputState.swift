/// An input channel's bookkeeping: the bytes the console's owner left for a program, whether more may
/// come, and the reader that waits for them, without the waiting.
///
/// A delivery is taken whole or not at all, so the owner never has to remember how much of a line went
/// in. The reader takes what there is, in order, as much at a time as it likes. A line the owner had to
/// throw away reaches the reader as a failure of its own, after the bytes before it, so the program
/// never mistakes it for the end of its input.
///
/// - Context: Thread, one caller at a time. The state allocates, as arrays do.
public struct ConsoleInputState<Reader> {
    /// What a reader gets.
    public enum Outcome: Equatable, Sendable {
        /// The next bytes, at least one.
        case bytes([UInt8])

        /// Nothing yet: the reader waits.
        case empty

        /// Nothing, now or ever again: the owner closed the input, and every byte was taken.
        case ended

        /// A line too long to deliver was thrown away here. Said once; the next read goes on after it.
        case lineDiscarded
    }

    /// How many bytes wait at most.
    public let capacity: Int

    /// Whether the owner will deliver nothing more. Never cleared.
    public private(set) var isClosed = false

    /// Bytes delivered and not yet taken, oldest first.
    private var bytes: [UInt8] = []

    /// Whether a line was thrown away after ``bytes``.
    private var hasDiscardedLine = false

    /// How many readers the channel has.
    private var readerCount = 0

    /// Whether a reader was ever there, which tells an input nobody reads any more from one whose
    /// reader is yet to come.
    private var hadReader = false

    /// The readers waiting for bytes, first to wait first.
    private var waitingReaders: [Reader] = []

    /// Whether a reader waits and there is nothing for it: the owner may deliver the next line.
    public var isWanted: Bool { !waitingReaders.isEmpty && bytes.isEmpty && !hasDiscardedLine && !isClosed }

    /// Whether the last reader is gone: nothing delivered from now on will be read.
    public var isAbandoned: Bool { hadReader && readerCount == 0 }

    /// How many bytes wait.
    public var byteCount: Int { bytes.count }

    /// An input with no reader yet, with room for `capacity` bytes.
    public init(capacity: Int) {
        self.capacity = capacity
    }

    // MARK: - Delivering

    /// Adds all of `line`, and hands back the readers to wake; nil, changing nothing, when it does not
    /// fit, the channel is closed, or nobody will read it.
    public mutating func deliver(_ line: [UInt8]) -> [Reader]? {
        guard !isClosed, !isAbandoned, !hasDiscardedLine, line.count <= capacity - bytes.count else {
            return nil
        }

        bytes += line
        return line.isEmpty ? [] : takeWaitingReaders()
    }

    /// Records that a line was thrown away, and hands back the readers to wake.
    public mutating func discardLine() -> [Reader] {
        guard !isClosed else {
            return []
        }

        hasDiscardedLine = true
        return takeWaitingReaders()
    }

    /// Closes the input once, and hands back the readers to wake. What was delivered can still be read.
    public mutating func close() -> [Reader] {
        isClosed = true
        return takeWaitingReaders()
    }

    // MARK: - Reading

    /// Takes up to `limit` bytes, or says why there are none.
    ///
    /// - Precondition: `limit` is at least 1.
    public mutating func take(upTo limit: Int) -> Outcome {
        precondition(limit > 0, "a read of nothing takes nothing")

        guard bytes.isEmpty else {
            let count = min(limit, bytes.count)
            let taken = Array(bytes[..<count])
            bytes.removeFirst(count)
            return .bytes(taken)
        }

        guard !hasDiscardedLine else {
            hasDiscardedLine = false
            return .lineDiscarded
        }

        return isClosed ? .ended : .empty
    }

    /// Registers `reader`, which found nothing.
    public mutating func waitForBytes(_ reader: Reader) {
        waitingReaders.append(reader)
    }

    /// Hands back every reader waiting, for each to look whether it is to stop.
    public mutating func interruptReaders() -> [Reader] {
        takeWaitingReaders()
    }

    // MARK: - Opening and closing the reader's end

    /// Counts one more reader.
    public mutating func openReader() {
        readerCount += 1
        hadReader = true
    }

    /// Counts one reader fewer. With the last one gone, the bytes it left are dropped.
    public mutating func closeReader() {
        readerCount -= 1

        if readerCount == 0 {
            bytes.removeAll()
            hasDiscardedLine = false
        }
    }

    /// Empties the queue and returns its readers, first to wait first.
    private mutating func takeWaitingReaders() -> [Reader] {
        defer { waitingReaders.removeAll() }
        return waitingReaders
    }
}
