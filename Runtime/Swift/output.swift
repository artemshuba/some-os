/// The standard output of a Swift program in a box.
///
/// Embedded Swift's `print` hands over one byte at a time. This collects them and writes a line, or a
/// full buffer, in one request, so a line costs one trap.
///
/// `print` reports no failure, so the first one is kept here until the program exits: nothing is
/// written after it, and the program cannot exit with 0. A short write is no failure yet. Only the bytes
/// it left are sent again, and the answer to those says whether the output goes on.
///
/// A pipe whose reader is gone is a failure of its own: nobody will ever read what the program prints, so
/// the functions below end the program there.
///
/// Copyable only so that the global below is ready from the first instruction on (``OutputBuffer``).
///
/// - Context: The program's one thread. Allocates nothing.
struct ProgramOutput {
    /// The byte that ends a line.
    private static let lineFeed: UInt8 = 0x0A

    /// The bytes that wait to be written.
    private var buffer = OutputBuffer()

    /// How many bytes at the start of ``buffer`` wait.
    private var length = 0

    /// Whether any output was refused.
    private var isLost = false

    /// Whether it was lost because nobody is left to read it.
    private(set) var isReaderGone = false

    /// Whether the program lost something else: input, or diagnostics.
    private var hasLostElsewhere = false

    /// Whether nothing at all was lost so far.
    var isComplete: Bool { !isLost && !hasLostElsewhere }

    /// Takes one byte, and writes what waits when it ends a line or fills the buffer. Returns whether
    /// all output so far was accepted.
    mutating func append(_ byte: UInt8) -> Bool {
        guard !isLost else {
            return false
        }

        buffer.store(byte, at: length)
        length += 1

        // One condition, so a line feed in the buffer's last place makes one request.
        if byte == Self.lineFeed || length == OutputBuffer.byteCount {
            return flush()
        }

        return true
    }

    /// Writes the bytes that wait, if any. Returns whether all output so far was accepted.
    mutating func flush() -> Bool {
        guard !isLost else {
            return false
        }

        guard length > 0 else {
            return true
        }

        let waiting = length
        var written = 0
        length = 0

        while written < waiting {
            let remaining = waiting - written

            // The request copies the bytes before it returns, so the pointer does not outlive the call.
            let accepted = unsafe buffer.withBytes(from: written, count: remaining) { bytes, count in
                unsafe output_write(bytes, UInt(count))
            }

            // Without progress the next request could get the same answer for ever.
            guard accepted > 0, accepted <= remaining else {
                isLost = true
                isReaderGone = accepted == Int(OUTPUT_READER_GONE)
                return false
            }

            written += accepted
        }

        return true
    }

    /// Records a loss that happened elsewhere. The output goes on.
    mutating func noteLoss() {
        hasLostElsewhere = true
    }
}

/// The program's output, which the C functions below give `print`, the input and the program's exit to
/// write through.
///
/// This file is a module of its own, which no program imports. The state lies in the program's zeroed
/// data and is never shared or reused: every launch gets fresh pages.
///
/// Exempted from the compiler's check by hand: a program has one thread, and only the functions
/// below touch the output, none of which calls back into them.
nonisolated(unsafe) private var output = ProgramOutput()

/// What `putchar` returns for output that was lost: C's `EOF`.
private let lostOutput: Int32 = -1

/// Swift's output hook: `print` calls it as `putchar` for every byte, and ignores what it returns.
@c(putchar) @implementation
public func putchar(_ character: Int32) -> Int32 {
    let byte = UInt8(truncatingIfNeeded: character)

    guard unsafe output.append(byte) else {
        stopIfReaderGone()
        return lostOutput
    }

    return Int32(byte)
}

/// Writes the bytes that wait, before the program waits for input.
@c(output_flush) @implementation
public func output_flush() -> Int32 {
    guard unsafe output.flush() else {
        stopIfReaderGone()
        return lostOutput
    }

    return 0
}

/// Ends the program when nobody is left to read its output. `print` could not tell it, and one that prints
/// without end would go on for ever.
private func stopIfReaderGone() {
    if unsafe output.isReaderGone {
        output_stop(OUTPUT_READER_GONE_STATUS)
    }
}

/// Remembers a loss that happened outside the buffer.
@c(output_lose) @implementation
public func output_lose() {
    unsafe output.noteLoss()
}

/// Writes what is left when the program has returned `status`, and returns the status to exit with. One the
/// program chose to report a failure of its own stays, whatever became of the output.
@c(output_finish) @implementation
public func output_finish(_ status: Int32) -> Int32 {
    _ = unsafe output.flush()

    guard status == 0, unsafe !output.isComplete else {
        return status
    }

    return unsafe output.isReaderGone ? OUTPUT_READER_GONE_STATUS : OUTPUT_FAILURE_STATUS
}
