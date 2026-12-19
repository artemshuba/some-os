/// The program's input, for a program that tells a failure from the end of the input.
///
/// The standard library's `readLine()` reads the same input. It returns `nil` for both, and the program
/// that got such a `nil` for a failure cannot exit with 0.
public enum StandardInput {
    private static let lineFeed: UInt8 = 0x0A

    /// The next line, without its line feed unless `strippingNewline` is false; `nil` at the end of the
    /// input. Waits for one, after showing everything printed so far.
    public static func readLine(strippingNewline: Bool = true) throws(InputError) -> String? {
        var start: UnsafeMutablePointer<UInt8>?
        let byteCount = unsafe input_line(&start)

        guard byteCount >= 0 else {
            throw error(for: byteCount)
        }

        // The memory is this function's, `byteCount` bytes long, until it is released below.
        guard let line = unsafe start else {
            return nil
        }

        let endsLine = unsafe line[byteCount - 1] == lineFeed
        let keptCount = strippingNewline && endsLine ? byteCount - 1 : byteCount
        let text = unsafe String(decoding: UnsafeBufferPointer(start: line, count: keptCount), as: UTF8.self)
        unsafe line.deallocate()
        return text
    }

    private static func error(for code: Int) -> InputError {
        switch Int32(truncatingIfNeeded: code) {
        case INPUT_UNAVAILABLE: .unavailable
        case INPUT_LINE_DISCARDED: .lineDiscarded
        default: .refused
        }
    }
}
