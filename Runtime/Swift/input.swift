/// The standard input of a Swift program in a box.
///
/// A console hands over at most 64 bytes a call and a pipe what it holds, so a line may take several calls,
/// and one call may bring many lines. What comes after a line's end is kept for the next one.
///
/// - Context: The program's one thread. Allocates, as arrays do.
struct ProgramInput: ~Copyable {
    /// The kernel refused a read, or threw the line away.
    struct Refusal: Error {
        /// What the call returned, negative.
        let code: Int
    }

    /// The byte that ends a line.
    private static let lineFeed: UInt8 = 0x0A

    /// How many bytes are asked for at once: all a pipe holds (`BytePipe.capacity`).
    private static let chunkByteCount = 1024

    /// The bytes read last, with those of returned lines at the start.
    private var pending: [UInt8] = []

    /// Where the bytes not returned yet start in ``pending``.
    private var start = 0

    /// The next line with its line feed, or what there is of it at the end of the input; nothing when
    /// the input has ended. Writes the waiting output before it waits, so that a prompt is seen.
    ///
    /// A refusal drops the bytes read so far: they are the start of a line that has no end.
    mutating func readLine() throws(Refusal) -> [UInt8] {
        var searchStart = start

        while true {
            if let end = pending[searchStart...].firstIndex(of: Self.lineFeed) {
                let line = Array(pending[start...end])
                start = end + 1
                return line
            }

            // Only here, once for all the lines of a read: the bytes after them move.
            pending.removeFirst(start)
            start = 0
            searchStart = pending.count
            _ = output_flush()

            var result = 0
            let chunk = unsafe [UInt8](unsafeUninitializedCapacity: Self.chunkByteCount) { bytes, count in
                // The kernel fills the first `result` bytes, and none when it refuses.
                result = unsafe input_read(bytes.baseAddress, UInt(bytes.count))
                count = max(result, 0)
            }

            guard result >= 0 else {
                pending = []
                throw Refusal(code: result)
            }

            guard result > 0 else {
                let rest = pending
                pending = []
                return rest
            }

            pending += chunk
        }
    }
}

/// The program's input, which the two C functions below read through.
///
/// A module of its own, like the output and the heap, so that a program that never reads is linked
/// without it. Exempted from the compiler's check by hand: a program has one thread, and only the
/// functions below touch the input.
nonisolated(unsafe) private var input = ProgramInput()

/// What `readLine` gets when there is no line.
private let noLine = -1

/// The runtime's own way to read: every refusal reaches the caller.
@c(input_line) @implementation
public func input_line(_ line: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>) -> Int {
    do throws(ProgramInput.Refusal) {
        let bytes = try unsafe input.readLine()

        guard !bytes.isEmpty else {
            return 0
        }

        // The caller passes a variable of its own, live for the call, and releases the copy.
        let copy = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)

        for index in bytes.indices {
            unsafe (copy + index).initialize(to: bytes[index])
        }

        unsafe line.pointee = copy
        return bytes.count
    } catch {
        return error.code
    }
}

/// Swift's input hook. `readLine` cannot tell a failure from the end of the input, so the program's exit
/// does.
@c(swift_stdlib_readLine_stdin) @implementation
public func swift_stdlib_readLine_stdin(_ line: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>) -> Int {
    let count = unsafe input_line(line)

    if count < 0 {
        output_lose()
    }

    return count > 0 ? count : noLine
}
