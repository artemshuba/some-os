import Support

/// The way a domain's writes reach the console: a bounded buffer the writer's thread fills and the
/// thread that owns the console drains, line by line under the channel's name.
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
    static let lineFeed = UInt8(ascii: "\n")

    private static let reopenedReason: StaticString = "a console channel was given a writer after it closed"
    private static let unsharedReason: StaticString = "console channels drained together do not share their readiness"

    /// The channel's name, which starts every line written to it.
    let name: StaticString

    /// Bytes written and not yet drained, oldest first.
    private var bytes: [UInt8] = []

    /// How many slots reach the channel: its writers.
    private var writerCount = 0

    /// Whether the last writer is gone: once the bytes are drained, the reader stops. Never cleared.
    private var isClosed = false

    /// Whether the next byte shown starts a line on the console.
    private var atLineStart = true

    /// Signalled when bytes were added, or the channel closed; shared with the channels drained
    /// together with this one.
    private let filled: Event

    /// Writers waiting for room. One drain may leave room for several partial lines, with no
    /// further drain until every writer finishes. All must recheck the buffer.
    private let drained = Event()

    /// How many bytes the reader may show now: whole lines, or everything when the writer cannot go
    /// on until the reader takes some, or has closed.
    private var readyByteCount: Int {
        guard !isClosed, bytes.count < Self.capacity else {
            return bytes.count
        }

        guard let lastLineFeed = bytes.lastIndex(of: Self.lineFeed) else {
            return 0
        }

        return lastLineFeed + 1
    }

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
    /// one is closed and empty. Each line starts with the system name, `lineStart`, the channel name
    /// and a colon. If a writer filled the buffer mid-line, finish that line before printing another
    /// channel's line. End the last line too, even if its writer did not.
    ///
    /// - Precondition: the channels share their readiness (``init(name:sharingReadinessWith:)``).
    static func drain<Sink: ByteSink & ~Copyable>(
        _ channels: [ConsoleChannel],
        into console: inout Sink,
        lineStart: StaticString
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
            var showed = false

            for channel in open where channel.show(into: &console, lineStart: lineStart, unfinished: &unfinished) {
                showed = true
            }

            open.removeAll { $0.isClosed && $0.bytes.isEmpty }

            // Nothing was ready: wait for a writer. Writers are kernel code, never preempted, so none
            // can add bytes between the look above and the wait.
            if !showed && !open.isEmpty {
                first.filled.wait()
            }
        }
    }

    /// Writes everything written to the channel to `console` until it is closed and empty, as
    /// ``drain(_:into:lineStart:)`` does for one channel.
    func drain<Sink: ByteSink & ~Copyable>(into console: inout Sink, lineStart: StaticString) {
        Self.drain([self], into: &console, lineStart: lineStart)
    }

    // MARK: - Writing

    /// Adds the bytes of `chunk` to the channel, waiting for the reader whenever the buffer is full;
    /// returns how many it added. Whenever it would wait, it asks `shouldStop` first, and stops there
    /// when it says so.
    @discardableResult
    func write(_ chunk: Span<UInt8>, stoppingWhen shouldStop: () -> Bool = { false }) -> Int {
        for offset in chunk.indices {
            while bytes.count == Self.capacity {
                filled.signal()

                guard !shouldStop() else {
                    return offset
                }

                drained.wait()
            }

            bytes.append(chunk[offset])
        }

        filled.signal()
        return chunk.count
    }

    /// Lets every writer check whether to stop. The one being stopped may be last in the queue.
    func interruptWriter() {
        drained.wakeAll()
    }

    /// Counts one more writer: a slot now reaches the channel. Panics once the channel has closed.
    func openWriter() {
        guard !isClosed else {
            panic(Self.reopenedReason)
        }

        writerCount += 1
    }

    /// Counts one writer fewer; with the last one gone nothing more will be written, and the reader
    /// drains what is left and stops.
    func closeWriter() {
        writerCount -= 1

        guard writerCount == 0 else {
            return
        }

        isClosed = true
        filled.signal()
    }

    /// Closes the channel when no writer ever reached it, so that its reader stops waiting for one:
    /// for a channel made for a domain that will never start. One with a writer is left as it is.
    func closeUnused() {
        guard writerCount == 0, !isClosed else {
            return
        }

        isClosed = true
        filled.signal()
    }

    // MARK: - Private

    /// Shows the bytes ready on `console`, ending first the line `unfinished` left open if it is
    /// another channel's; ends the channel's own last line once it has closed. Returns whether it
    /// showed any byte.
    private func show<Sink: ByteSink & ~Copyable>(
        into console: inout Sink,
        lineStart: StaticString,
        unfinished: inout ConsoleChannel?
    ) -> Bool {
        let count = readyByteCount

        if count > 0 {
            if let other = unfinished, other !== self {
                console.write(Self.lineFeed)
                other.atLineStart = true
            }

            for byte in bytes[..<count] {
                if atLineStart {
                    console.writeDiagnostic(lineStart)
                    console.write(name)
                    console.write(": ")
                }

                console.write(byte)
                atLineStart = byte == Self.lineFeed
            }

            bytes.removeFirst(count)
            drained.wakeAll()
            unfinished = atLineStart ? nil : self
        }

        if isClosed && bytes.isEmpty && !atLineStart {
            console.write(Self.lineFeed)
            atLineStart = true
            unfinished = nil
        }

        return count > 0
    }
}
