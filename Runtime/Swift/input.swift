/// The standard input of a Swift program in a box.
///
/// The kernel hands over at most 64 bytes a call, so a line may take several. What comes after a line's
/// end is kept for the next one.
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

    /// How many bytes are asked for at once: all the kernel gives.
    private static let chunkByteCount = 64

    /// Bytes read and not returned yet.
    private var pending: [UInt8] = []

    /// The next line with its line feed, or what there is of it at the end of the input; nothing when
    /// the input has ended. Writes the waiting output before it waits, so that a prompt is seen.
    ///
    /// A refusal drops the bytes read so far: they are the start of a line that has no end.
    mutating func readLine() throws(Refusal) -> [UInt8] {
        var searchedCount = 0

        while true {
            if let end = pending[searchedCount...].firstIndex(of: Self.lineFeed) {
                let line = Array(pending[...end])
                pending.removeFirst(line.count)
                return line
            }

            searchedCount = pending.count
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
