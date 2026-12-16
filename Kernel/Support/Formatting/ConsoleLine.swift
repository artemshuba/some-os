/// One bounded ASCII command line. The caller owns the terminal and supplies its bytes.
/// - Context: Thread, after heap start. Invalid or overlong lines never execute a prefix.
public struct ConsoleLine {
    /// What to do with a received byte, including terminal echo.
    public enum Action: Equatable {
        case ignore
        case echo
        case erase
        case empty
        case tooLong
        case unknown
        case help
        case about
        case version
        case shutdown
    }

    /// Keep a bad paste from growing the line indefinitely.
    private static let limit = 80

    private var bytes: [UInt8] = []
    private var overflow = false
    private var afterReturn = false

    /// A fresh line at the first prompt.
    public init() {}

    /// CR, LF and CRLF each submit one command. Both common erase keys edit the last byte.
    public mutating func receive(_ byte: UInt8) -> Action {
        let skip = afterReturn && byte == UInt8(ascii: "\n")
        afterReturn = byte == UInt8(ascii: "\r")
        if skip { return .ignore }

        if afterReturn || byte == UInt8(ascii: "\n") {
            defer {
                bytes.removeAll(keepingCapacity: true)
                overflow = false
            }
            if overflow { return .tooLong }

            // These are ASCII bytes. String equality would pull in Unicode normalization.
            if bytes.isEmpty { return .empty }
            if bytes.elementsEqual("help".utf8) { return .help }
            if bytes.elementsEqual("about".utf8) { return .about }
            if bytes.elementsEqual("version".utf8) { return .version }
            if bytes.elementsEqual("shutdown".utf8) { return .shutdown }
            return .unknown
        }

        if overflow { return .ignore }
        let backspace: UInt8 = 8
        let delete: UInt8 = 127
        if byte == backspace || byte == delete {
            return bytes.popLast() == nil ? .ignore : .erase
        }

        guard (UInt8(ascii: " ")...UInt8(ascii: "~")).contains(byte) else { return .ignore }
        guard bytes.count < Self.limit else {
            overflow = true
            return .ignore
        }

        bytes.append(byte)
        return .echo
    }
}
