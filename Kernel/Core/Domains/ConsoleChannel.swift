import Drivers
import Support

/// The way a box's writes reach the console: a bounded buffer the box's thread fills and the thread
/// that owns the console drains, line by line under the box's name.
///
/// The box never touches the console's registers, and the console's owner never runs a box's code;
/// the channel is all they share. When the buffer is full the box's thread waits, not the kernel.
///
/// A class: the box's capability and the console's owner share one channel.
///
/// - Context: Thread, both sides.
final class ConsoleChannel {
    /// How many bytes wait at most before the writer waits for the reader: a few lines.
    private static let capacity = 256

    /// The byte that ends a line.
    private static let lineFeed = UInt8(ascii: "\n")

    /// The box's name, which starts every line it writes.
    let name: StaticString

    /// Bytes written and not yet drained, oldest first.
    private var bytes: [UInt8] = []

    /// Whether the writer is gone: once the bytes are drained, the reader stops.
    private var isClosed = false

    /// Signalled when bytes were added, or the channel closed.
    private let filled = Event()

    /// Signalled when the reader took the bytes.
    private let drained = Event()

    init(name: StaticString) {
        self.name = name
    }

    /// Adds the bytes of `chunk` to the channel, waiting for the reader whenever the buffer is full.
    func write<Chunk: ByteSource>(_ chunk: Chunk) {
        for offset in 0..<chunk.byteCount {
            while bytes.count == Self.capacity {
                filled.signal()
                drained.wait()
            }

            bytes.append(chunk.byte(at: offset))
        }

        filled.signal()
    }

    /// Says nothing more will be written. The reader drains what is left and stops.
    func close() {
        isClosed = true
        filled.signal()
    }

    /// Writes everything written to the channel to `console` until it is closed and empty, each line
    /// started with `lineStart`, the box's name and a colon. A last line without an end gets one.
    func drain(into console: inout Console, lineStart: StaticString) {
        var atLineStart = true

        while true {
            while bytes.isEmpty && !isClosed {
                filled.wait()
            }

            if bytes.isEmpty {
                break
            }

            for byte in bytes {
                if atLineStart {
                    console.write(lineStart)
                    console.write(name)
                    console.write(": ")
                }

                console.write(byte)
                atLineStart = byte == Self.lineFeed
            }

            bytes.removeAll(keepingCapacity: true)
            drained.signal()
        }

        if !atLineStart {
            console.write(Self.lineFeed)
        }
    }
}
