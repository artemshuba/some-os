/// One bounded ASCII command line. The caller owns the terminal and supplies its bytes.
/// - Context: Thread, after heap start. Invalid or overlong lines never execute a prefix.
public struct ConsoleLine {
    /// What to do with a received byte, including terminal echo.
    public enum Action: Equatable {
        case ignore
        case echo
        case erase
        case submit([UInt8])
        case tooLong

        /// The line held a byte that is not printable ASCII. Dropping the byte alone could turn the
        /// line into another command.
        case invalid

        /// Ctrl+C threw away a line that held something.
        case interrupt
    }

    /// Ctrl+C, ASCII's end of text.
    private static let interruptByte: UInt8 = 3

    /// Ctrl+D, ASCII's end of transmission.
    private static let endOfInputByte: UInt8 = 4

    private var bytes: [UInt8] = []

    /// What the next terminator reports instead of the line, once the line cannot be used.
    private var defect: Action?
    private var afterReturn = false

    /// A fresh line at the first prompt.
    public init() {}

    /// CR, LF and CRLF each submit one command. Both common erase keys edit the last byte.
    public mutating func receive(_ byte: UInt8) -> Action {
        let skip = afterReturn && byte == UInt8(ascii: "\n")
        afterReturn = byte == UInt8(ascii: "\r")
        if skip { return .ignore }

        if afterReturn || byte == UInt8(ascii: "\n") {
            return finish()
        }

        if byte == Self.interruptByte {
            let isEmpty = bytes.isEmpty && defect == nil
            _ = finish()
            return isEmpty ? .ignore : .interrupt
        }

        if defect != nil { return .ignore }

        // With nothing typed it has nothing to end. Inside a line it is a byte like any other that is not
        // printable: left out, it would join the two halves into another command.
        if byte == Self.endOfInputByte && bytes.isEmpty { return .ignore }

        let backspace: UInt8 = 8
        let delete: UInt8 = 127
        if byte == backspace || byte == delete {
            return bytes.popLast() == nil ? .ignore : .erase
        }

        guard CommandLimits.isPrintable(byte) else {
            defect = .invalid
            return .ignore
        }

        guard bytes.count < CommandLimits.lineByteCount else {
            defect = .tooLong
            return .ignore
        }

        bytes.append(byte)
        return .echo
    }

    /// Ends the line as it is, without a terminator, and starts the next one. Returns
    /// ``Action/submit(_:)``, or what is wrong with the line.
    public mutating func finish() -> Action {
        defer {
            bytes.removeAll(keepingCapacity: true)
            defect = nil
        }

        return defect ?? .submit(bytes)
    }
}
