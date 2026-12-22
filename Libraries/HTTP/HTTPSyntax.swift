/// The byte classes of HTTP's grammar (RFC 9110, section 5.6, and RFC 9112).
enum HTTPSyntax {
    /// Line feed, which ends a line.
    static let lineFeed: UInt8 = 0x0A

    /// Carriage return, which may stand only right before the line feed that ends a line.
    static let carriageReturn: UInt8 = 0x0D

    /// The one space that separates the parts of the request line.
    static let space: UInt8 = 0x20

    /// Horizontal tab, optional whitespace beside a field value.
    static let tab: UInt8 = 0x09

    /// The colon that ends a field name.
    static let colon: UInt8 = 0x3A

    /// The slash that starts an origin-form target.
    static let slash: UInt8 = 0x2F

    /// The full stop between the major and minor version.
    static let period: UInt8 = 0x2E

    /// The question mark that starts the query of a target.
    static let questionMark: UInt8 = 0x3F

    /// Whether `byte` may stand in a token, such as a method or a field name (`tchar`).
    static func isToken(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E: true
        default: false
        }
    }

    /// Whether `byte` may stand in a request target: a visible ASCII character.
    static func isTarget(_ byte: UInt8) -> Bool {
        (0x21...0x7E).contains(byte)
    }

    /// Whether `byte` may stand in a field value: a visible character, obsolete text, a space or a tab.
    static func isFieldValue(_ byte: UInt8) -> Bool {
        byte == space || byte == tab || (0x21...0x7E).contains(byte) || byte >= 0x80
    }

    /// Whether `byte` is optional whitespace: a space or a tab.
    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == space || byte == tab
    }

    /// Whether `bytes` spell `word` in ASCII, ignoring the case of letters. `word` is lowercase.
    static func matches(_ bytes: ArraySlice<UInt8>, _ word: String) -> Bool {
        bytes.elementsEqual(word.utf8) { byte, letter in lowercased(byte) == letter }
    }

    /// `byte` with an uppercase ASCII letter made lowercase.
    static func lowercased(_ byte: UInt8) -> UInt8 {
        (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }

    /// The value of `bytes` as a decimal number of at most `maximumDigits` digits; nil when it is empty,
    /// longer, or has anything but digits.
    static func decimal(_ bytes: ArraySlice<UInt8>, maximumDigits: Int) -> Int? {
        guard !bytes.isEmpty, bytes.count <= maximumDigits else { return nil }

        var value = 0
        for byte in bytes {
            guard (0x30...0x39).contains(byte) else { return nil }
            value = value * 10 + Int(byte - 0x30)
        }

        return value
    }
}
