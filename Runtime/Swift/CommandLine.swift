/// The words the program was started with. The name and the property are the standard library's, whose
/// Embedded build has neither.
public enum CommandLine {
    /// The command's name, then its operands, each as it was typed, without its quotes. Empty when the
    /// program was started without any.
    ///
    /// Made anew from the kernel's record at every call: a program that never asks allocates nothing
    /// for it. The record is printable ASCII, so every word is a valid `String`.
    public static var arguments: [String] {
        var arguments: [String] = []

        for index in 0..<program_argument_count() {
            guard let word = unsafe program_argument(index) else {
                break
            }

            arguments.append(unsafe string(at: word))
        }

        return arguments
    }

    /// The word at `start`. `String(cString:)` would do, but it calls C's `strlen`, which a program
    /// does not have.
    private static func string(at start: UnsafePointer<UInt8>) -> String {
        var byteCount = 0

        // The record ends every word with a NUL and stays as it is while the program runs.
        while unsafe start[byteCount] != 0 {
            byteCount += 1
        }

        return unsafe String(decoding: UnsafeBufferPointer(start: start, count: byteCount), as: UTF8.self)
    }
}
