/// A console channel's bookkeeping: the bytes its writers left and its reader has yet to show, how many
/// writers there are, and those that wait for room, without the waiting.
///
/// A write adds what fits, and the caller decides to wait for the rest: it registers with
/// ``waitForRoom(_:)``, and whoever makes room, or wants a writer to look whether it is to stop, gets back
/// every writer waiting, to wake. All, not one: the reader may show everything there is and find nothing
/// more to do until every writer has finished, so a writer left waiting would wait for ever. Nobody changes
/// the channel between a write that did not fit and the registration.
///
/// - Context: Thread, one caller at a time. The state allocates, as arrays do.
public struct ConsoleChannelState<Writer> {
    /// The byte that ends a line.
    public static var lineFeed: UInt8 { UInt8(ascii: "\n") }

    /// How many bytes wait at most before a writer waits for the reader.
    public let capacity: Int

    /// Whether the last writer is gone: nothing more will be written. Never cleared.
    public private(set) var isClosed = false

    /// Bytes written and not yet taken, oldest first.
    private var bytes: [UInt8] = []

    /// How many writers the channel has.
    private var writerCount = 0

    /// How many writers wait for an answer to what they wrote.
    private var awaitedAnswerCount = 0

    /// The writers waiting for room, first to wait first.
    private var waitingWriters: [Writer] = []

    /// Whether the reader is done with the channel: it is closed, and every byte was taken.
    public var isFinished: Bool { isClosed && bytes.isEmpty }

    /// How many bytes the reader may take now: whole lines, or everything when no writer can go on until
    /// the reader takes some, when one waits for an answer to a line it has not ended, or when none is
    /// left.
    private var readyByteCount: Int {
        guard !isClosed, bytes.count < capacity, awaitedAnswerCount == 0 else {
            return bytes.count
        }

        guard let lastLineFeed = bytes.lastIndex(of: Self.lineFeed) else {
            return 0
        }

        return lastLineFeed + 1
    }

    /// An empty channel with no writer yet, with room for `capacity` bytes.
    public init(capacity: Int) {
        self.capacity = capacity
    }

    // MARK: - Writing

    /// Adds the bytes of `chunk` from `offset` on, as many as there is room for; returns how many.
    public mutating func write(_ chunk: Span<UInt8>, from offset: Int) -> Int {
        let count = min(chunk.count - offset, capacity - bytes.count)

        for index in offset..<offset + count {
            bytes.append(chunk[index])
        }

        return count
    }

    /// Registers `writer`, whose bytes did not all fit.
    public mutating func waitForRoom(_ writer: Writer) {
        waitingWriters.append(writer)
    }

    /// Hands back every writer waiting, first to wait first, for each to look whether it is to stop. The one
    /// that is may be the last of them.
    public mutating func interruptWriters() -> [Writer] {
        return takeWaitingWriters()
    }

    /// Says that a writer starts, or stops, waiting for an answer: its question may be a line without an
    /// end, which must be shown before anyone can answer it.
    public mutating func setAwaitsAnswer(_ awaits: Bool) {
        awaitedAnswerCount += awaits ? 1 : -1
    }

    // MARK: - Reading

    /// Takes the bytes that may be shown now, and hands back every writer waiting for the room they leave,
    /// first to wait first; takes nothing and hands back nobody when none may.
    public mutating func takeReady() -> (bytes: [UInt8], waking: [Writer]) {
        let count = readyByteCount

        guard count > 0 else {
            return ([], [])
        }

        let ready = Array(bytes[..<count])
        bytes.removeFirst(count)
        return (ready, takeWaitingWriters())
    }

    // MARK: - Opening and closing

    /// Counts one more writer; false, changing nothing, once the channel has closed.
    public mutating func openWriter() -> Bool {
        guard !isClosed else {
            return false
        }

        writerCount += 1
        return true
    }

    /// Counts one writer fewer. Returns whether it was the last: the channel has closed, and its reader has
    /// to look.
    public mutating func closeWriter() -> Bool {
        writerCount -= 1
        return closeUnused()
    }

    /// Closes the channel when it has no writer. Returns whether it closed now, and its reader has to look.
    public mutating func closeUnused() -> Bool {
        guard writerCount == 0, !isClosed else {
            return false
        }

        isClosed = true
        return true
    }

    /// Empties the queue and returns its writers, first to wait first.
    private mutating func takeWaitingWriters() -> [Writer] {
        defer { waitingWriters.removeAll() }
        return waitingWriters
    }
}
