import Support

/// The way a domain's writes reach the console: a bounded buffer the writer's thread fills and the
/// thread that owns the console drains, line by line, optionally under the channel's name.
///
/// A box or a typed domain writes to it through a console capability, a slot that reaches it; the
/// writer never touches the console's registers, and the console's owner never runs the writer's
/// code. When the buffer is full the writer's thread waits, not the kernel; a box being stopped is
/// woken from that wait (``interruptWriter()``).
///
/// Every slot that reaches the channel is one writer, and the channel closes with its last
/// (``openWriter()``, ``closeWriter()``), so one writer's end does not cut off another's lines.
///
/// One thread may drain several channels at once (``drain(_:into:lineStart:)``), whichever has
/// lines ready, so that a writer whose buffer is full is never kept waiting behind another channel
/// that is still open. Such channels share one readiness event, given when they are made.
///
/// A class: the slots and the console's owner share one channel.
///
/// - Context: Thread, both sides.
final class ConsoleChannel {
    /// How many bytes wait at most before the writer waits for the reader: a few lines.
    private static let capacity = 256

    /// The byte that ends a line.
    static var lineFeed: UInt8 { ConsoleChannelState<KernelThread>.lineFeed }

    private static let reopenedReason: StaticString = "a console channel was given a writer after it closed"
    private static let unsharedReason: StaticString = "console channels drained together do not share their readiness"

    /// The channel's name, which starts each diagnostic line.
    let name: StaticString

    /// The bytes not yet drained, the count of the slots that reach the channel, and the threads that wait
    /// for room.
    private var state = ConsoleChannelState<KernelThread>(capacity: ConsoleChannel.capacity)

    /// Whether the next byte shown starts a line on the console.
    private var atLineStart = true

    /// Signalled when bytes were added, or the channel closed; shared with the channels drained
    /// together with this one.
    private let filled: Event

    /// A channel named `name`, drained alone.
    convenience init(name: StaticString) {
        self.init(name: name, filled: Event())
    }

    /// A channel named `name`, drained together with `other` and every channel that shares with it.
    convenience init(name: StaticString, sharingReadinessWith other: ConsoleChannel) {
        self.init(name: name, filled: other.filled)
    }

    private init(name: StaticString, filled: Event) {
        self.name = name
        self.filled = filled
    }

    // MARK: - Reading

    /// Writes everything written to `channels` to `console`, whichever has lines ready, until every
    /// one is closed and empty. With a prefix, each line starts with the system name, `lineStart`, the channel name
    /// and a colon. If a writer filled the buffer mid-line, finish that line before printing another
    /// channel's line. End the last line too, even if its writer did not.
    ///
    /// - Precondition: the channels share their readiness (``init(name:sharingReadinessWith:)``).
    static func drain<Sink: ByteSink & ~Copyable>(
        _ channels: [ConsoleChannel],
        into console: inout Sink,
        lineStart: StaticString?
    ) {
        guard let first = channels.first else {
            return
        }

        guard channels.allSatisfy({ $0.filled === first.filled }) else {
            panic(unsharedReason)
        }

        var open = channels
        var unfinished: ConsoleChannel?

        while !open.isEmpty {
            let hasShown = showReady(&open, into: &console, lineStart: lineStart, unfinished: &unfinished)

            // Nothing was ready: wait for a writer. Writers are kernel code, never preempted, so none
            // can add bytes between the look above and the wait.
            if !hasShown && !open.isEmpty {
                first.filled.wait()
            }
        }
    }

    /// As ``drain(_:into:lineStart:)``, for an owner that cannot wait for ever: looks once a tick while
    /// nothing is ready, and gives up once the tick `limit` has come. Returns whether every channel is closed
    /// and empty; one that is not keeps what it holds for the next drain, and a line it left open is ended.
    static func drain<Sink: ByteSink & ~Copyable>(
        _ channels: [ConsoleChannel],
        into console: inout Sink,
        lineStart: StaticString?,
        untilTick limit: UInt64
    ) -> Bool {
        var open = channels
        var unfinished: ConsoleChannel?

        while !open.isEmpty && InterruptPath.tickCount < limit {
            if !showReady(&open, into: &console, lineStart: lineStart, unfinished: &unfinished) && !open.isEmpty {
                Scheduler.sleep(ticks: 1)
            }
        }

        if let unfinished {
            console.write(lineFeed)
            unfinished.atLineStart = true
        }

        return open.isEmpty
    }

    /// Writes everything written to the channel to `console` until it is closed and empty, as
    /// ``drain(_:into:lineStart:)`` does for one channel. Pass nil for foreground output without a prefix.
    func drain<Sink: ByteSink & ~Copyable>(into console: inout Sink, lineStart: StaticString?) {
        Self.drain([self], into: &console, lineStart: lineStart)
    }

    /// Whether the channel is closed and every byte was taken.
    var isFinished: Bool { state.isFinished }

    /// Takes what may be shown now, nothing when nothing may, for an owner that looks rather than waits
    /// and adds nothing of its own. At most the channel's capacity.
    func takeReady() -> [UInt8] {
        let ready = state.takeReady()
        Self.wake(ready.waking)
        return ready.bytes
    }

    // MARK: - Writing

    /// Adds the bytes of `chunk` to the channel, waiting for the reader whenever the buffer is full;
    /// returns how many it added. Whenever it would wait, it asks `shouldStop` first, and stops there
    /// when it says so.
    @discardableResult
    func write(_ chunk: Span<UInt8>, stoppingWhen shouldStop: () -> Bool = { false }) -> Int {
        var writtenCount = 0

        while true {
            writtenCount += state.write(chunk, from: writtenCount)
            filled.signal()

            guard writtenCount < chunk.count, !shouldStop() else {
                return writtenCount
            }

            waitForRoom()
        }
    }

    /// Lets every writer check whether to stop. The one being stopped may be last in the queue.
    func interruptWriter() {
        Self.wake(state.interruptWriters())
    }

    /// Says that a writer starts, or stops, waiting for input. While it waits, the reader gets even a
    /// line that is not finished: the prompt the input answers.
    func setAwaitsAnswer(_ awaits: Bool) {
        state.setAwaitsAnswer(awaits)

        if awaits {
            filled.signal()
        }
    }

    /// Counts one more writer: a slot now reaches the channel. Panics once the channel has closed.
    func openWriter() {
        guard state.openWriter() else {
            panic(Self.reopenedReason)
        }
    }

    /// Counts one writer fewer; with the last one gone nothing more will be written, and the reader
    /// drains what is left and stops.
    func closeWriter() {
        if state.closeWriter() {
            filled.signal()
        }
    }

    /// Closes the channel when no writer ever reached it, so that its reader stops waiting for one:
    /// for a channel made for a domain that will never start. One with a writer is left as it is.
    func closeUnused() {
        if state.closeUnused() {
            filled.signal()
        }
    }

    // MARK: - Private

    /// Shows what is ready in each of `channels`, and leaves in it those that are still open. Returns whether
    /// there was anything.
    private static func showReady<Sink: ByteSink & ~Copyable>(
        _ channels: inout [ConsoleChannel],
        into console: inout Sink,
        lineStart: StaticString?,
        unfinished: inout ConsoleChannel?
    ) -> Bool {
        var hasShown = false

        for channel in channels where channel.show(into: &console, lineStart: lineStart, unfinished: &unfinished) {
            hasShown = true
        }

        channels.removeAll { $0.state.isFinished }
        return hasShown
    }

    /// Makes each of `writers` ready to run.
    private static func wake(_ writers: [KernelThread]) {
        for writer in writers {
            Scheduler.makeReady(writer)
        }
    }

    /// Blocks the running thread until the reader makes room, or the writers are interrupted.
    ///
    /// Panics in a task's code, which must not block its thread.
    private func waitForRoom() {
        // Both check the context before anything changes.
        let writer = Scheduler.current
        Scheduler.requireMaySwitch()

        state.waitForRoom(writer)
        Scheduler.block()
    }

    /// Shows the bytes ready on `console`, ending first the line `unfinished` left open if it is
    /// another channel's; ends the channel's own last line once it has closed. Returns whether it
    /// showed any byte.
    private func show<Sink: ByteSink & ~Copyable>(
        into console: inout Sink,
        lineStart: StaticString?,
        unfinished: inout ConsoleChannel?
    ) -> Bool {
        let ready = state.takeReady()

        if !ready.bytes.isEmpty {
            if let other = unfinished, other !== self {
                console.write(Self.lineFeed)
                other.atLineStart = true
            }

            for byte in ready.bytes {
                if atLineStart, let lineStart {
                    console.writeDiagnostic(lineStart)
                    console.write(name)
                    console.write(": ")
                }

                console.write(byte)
                atLineStart = byte == Self.lineFeed
            }

            Self.wake(ready.waking)
            unfinished = atLineStart ? nil : self
        }

        if state.isFinished && !atLineStart {
            console.write(Self.lineFeed)
            atLineStart = true
            unfinished = nil
        }

        return !ready.bytes.isEmpty
    }
}
