import Support

/// Writers and a reader of one console channel, as the kernel's threads use it: a writer whose bytes did not
/// all fit sleeps until it is woken, then goes on or, when asked to stop, gives up.
///
/// The model is the whole text that was written and how much of it was shown. A writer asleep while there is
/// room is one nobody will ever wake.
struct ConsoleChannelModel: StepModel {
    /// One thing a writer or the reader does. Writers are numbered, and share the few numbers there are.
    enum Step {
        /// A writer that has nothing left to write starts on `count` bytes; every `lineLength`-th ends a line.
        case write(writer: Int, count: Int, lineLength: Int)

        /// A writer that is awake goes on with what it has left.
        case goOn(writer: Int)

        /// A writer is asked to stop, and whoever waits is woken to look.
        case stop(writer: Int)

        /// A writer that has nothing left to write closes.
        case close(writer: Int)

        /// The reader shows what it may.
        case read
    }

    /// One writer.
    private struct Writer {
        /// What it has yet to write.
        var rest: [UInt8] = []

        /// Whether it waits for room.
        var isAsleep = false

        /// Whether it was asked to stop.
        var isToStop = false

        /// Whether it closed.
        var isClosed = false
    }

    /// Small, so that the channel is often full.
    private static let capacity = 8

    private static let writerCount = 3

    /// The most bytes a writer starts on at once: more than the channel holds, twice over.
    private static let longestWrite: UInt64 = 20

    /// The longest line, a little more than the channel holds.
    private static let longestLine: UInt64 = 10

    /// The real bookkeeping.
    private var state = ConsoleChannelState<Int>(capacity: capacity)

    private var writers = Array(repeating: Writer(), count: writerCount)

    /// Every byte the channel took.
    private var written: [UInt8] = []

    /// How many of them the reader showed.
    private var shownCount = 0

    /// What follows from the history alone: whole lines may be shown, or all there is when the channel is full
    /// or closed.
    private var mayBeShown: ArraySlice<UInt8> {
        let unshown = written[shownCount...]

        if unshown.count == Self.capacity || writers.allSatisfy(\.isClosed) {
            return unshown
        }

        var whole = unshown

        while let last = whole.last, last != UInt8(ascii: "\n") {
            whole.removeLast()
        }

        return whole
    }

    init() {
        for _ in writers {
            _ = state.openWriter()
        }
    }

    static func randomStep(from random: inout SplitMix) -> Step {
        let writer = Int(random.next() % UInt64(writerCount))

        switch random.next() % 20 {
        case 0..<7:
            let count = Int(random.next() % (longestWrite + 1))
            return .write(writer: writer, count: count, lineLength: 1 + Int(random.next() % longestLine))

        case 7..<13:
            return .goOn(writer: writer)

        case 13:
            return .stop(writer: writer)

        case 14:
            return .close(writer: writer)

        default:
            return .read
        }
    }

    mutating func take(_ step: Step) -> String? {
        switch step {
        case .write(let writer, let count, let lineLength):
            guard writers[writer].rest.isEmpty, !writers[writer].isClosed else {
                return nil
            }

            writers[writer].rest = (0..<count).map { index in
                (index + 1).isMultiple(of: lineLength) ? UInt8(ascii: "\n") : UInt8(ascii: "a") + UInt8(index)
            }

            return goOn(writer) ?? complaintAboutSleepers

        case .goOn(let writer):
            return goOn(writer) ?? complaintAboutSleepers

        case .stop(let writer):
            writers[writer].isToStop = true
            wake(state.interruptWriters())
            return writers[writer].isAsleep ? "a stop did not reach writer \(writer)" : complaintAboutSleepers

        case .close(let writer):
            return close(writer) ?? complaintAboutSleepers

        case .read:
            return read() ?? complaintAboutSleepers
        }
    }

    mutating func settle() -> String? {
        // The reader and the writers take turns until there is nothing to show and nobody has anything left to
        // write. Every round shows a byte, or is the last.
        while true {
            for writer in writers.indices {
                if let complaint = goOn(writer) {
                    return complaint
                }
            }

            let shownBefore = shownCount

            if let complaint = read() {
                return complaint
            }

            if shownCount == shownBefore && writers.allSatisfy(\.rest.isEmpty) {
                break
            }

            if shownCount == shownBefore && writers.allSatisfy({ $0.isAsleep || $0.rest.isEmpty }) {
                return "the reader has nothing to show, and a writer waits for room"
            }
        }

        for writer in writers.indices {
            if let complaint = close(writer) {
                return complaint
            }
        }

        return read() ?? (state.isFinished ? nil : "the channel is closed and read, and not finished")
    }

    /// Has `writer` write what fits of what it has left, unless it sleeps, and then sleep or give the rest up.
    private mutating func goOn(_ writer: Int) -> String? {
        guard !writers[writer].isAsleep, !writers[writer].rest.isEmpty else {
            return nil
        }

        let rest = writers[writer].rest
        let room = Self.capacity - (written.count - shownCount)
        let count = state.write(rest.span, from: 0)

        guard count == min(room, rest.count) else {
            return "with room for \(room) of \(rest.count) bytes, \(count) were taken"
        }

        written += rest[..<count]
        writers[writer].rest.removeFirst(count)

        if writers[writer].isToStop {
            writers[writer].rest = []
        } else if !writers[writer].rest.isEmpty {
            writers[writer].isAsleep = true
            state.waitForRoom(writer)
        }

        return nil
    }

    /// Closes `writer` when it has nothing left to write.
    private mutating func close(_ writer: Int) -> String? {
        guard writers[writer].rest.isEmpty, !writers[writer].isClosed else {
            return nil
        }

        writers[writer].isClosed = true
        let isLast = writers.allSatisfy(\.isClosed)

        guard state.closeWriter() == isLast, state.isClosed == isLast else {
            return "the channel closed before its last writer, or not with it"
        }

        return state.closeUnused() ? "the channel closed twice" : nil
    }

    /// Has the reader show what it may, and wakes whoever it is told to.
    private mutating func read() -> String? {
        let expected = Array(mayBeShown)
        let (bytes, waking) = state.takeReady()

        guard bytes == expected else {
            return "\(bytes) were shown in place of \(expected)"
        }

        shownCount += bytes.count
        wake(waking)
        return nil
    }

    private mutating func wake(_ waking: [Int]) {
        for writer in waking {
            writers[writer].isAsleep = false
        }
    }

    /// A writer sleeps only while the channel is full.
    private var complaintAboutSleepers: String? {
        guard written.count - shownCount < Self.capacity,
            let sleeper = writers.firstIndex(where: \.isAsleep)
        else {
            return nil
        }

        return "writer \(sleeper) sleeps though there is room"
    }
}
