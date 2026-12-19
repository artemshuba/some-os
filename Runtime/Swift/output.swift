/// The standard output of a Swift program in a box.
///
/// Embedded Swift's `print` hands over one byte at a time. This collects them and writes a line, or a
/// full buffer, in one request, so a line costs one trap.
///
/// `print` reports no failure, so the first one is kept here until the program exits: nothing is
/// written after it, and the program cannot exit with 0. A short write counts as a failure. The bytes
/// it took are already in the console, and sending the buffer again would repeat them.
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

    /// Whether any output was refused or cut short.
    private var isLost = false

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
        length = 0

        // The request copies the bytes before it returns, so the pointer does not outlive the call.
        let accepted = unsafe buffer.withFirst(waiting) { bytes, count in
            unsafe output_write(bytes, UInt(count))
        }

        if accepted != waiting {
            isLost = true
        }

        return !isLost
    }
}

/// The program's output, which the two C functions below give `print` and the program's exit to write
/// through.
///
/// This file is a module of its own, which no program imports. The state lies in the program's zeroed
/// data and is never shared or reused: every launch gets fresh pages.
///
/// Exempted from the compiler's check by hand: a program has one thread, and only the two functions
/// below touch the output, neither of which calls back into them.
nonisolated(unsafe) private var output = ProgramOutput()

/// What `putchar` returns for output that was lost: C's `EOF`.
private let lostOutput: Int32 = -1

/// Swift's output hook: `print` calls it as `putchar` for every byte, and ignores what it returns.
@c(putchar) @implementation
public func putchar(_ character: Int32) -> Int32 {
    let byte = UInt8(truncatingIfNeeded: character)
    return unsafe output.append(byte) ? Int32(byte) : lostOutput
}

/// Writes what is left when the program has returned `status`, and returns the status to exit with.
@c(output_finish) @implementation
public func output_finish(_ status: Int32) -> Int32 {
    let isComplete = unsafe output.flush()
    return status == 0 && !isComplete ? OUTPUT_FAILURE_STATUS : status
}
