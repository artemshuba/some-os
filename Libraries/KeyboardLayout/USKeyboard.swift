/// US ASCII keys from VirtIO input events (virtio 1.3, 5.8.6).
/// Key numbers follow Linux include/uapi/linux/input-event-codes.h.
/// - Context: One instance per keyboard, in event order.
public struct USKeyboard {
    /// Two 16-bit fields followed by one 32-bit value, all little-endian.
    public static let eventSize = 8

    /// What Ctrl+C and Ctrl+D send, as on a terminal: ASCII's end of text and end of transmission.
    private static let interrupt: UInt8 = 3
    private static let endOfInput: UInt8 = 4

    /// The positions of the Control keys among ``shortcuts``.
    private static let controls: UInt8 = 0b11

    /// Left and right modifiers must be released independently.
    private var shifts: UInt8 = 0
    private var shortcuts: UInt8 = 0
    private var capsLock = false

    /// Shift, Control, Alt, Meta and Caps Lock, independent of printable text.
    public var modifiers: UInt8 {
        var mask: UInt8 = shifts == 0 ? 0 : 1
        if shortcuts & 3 != 0 { mask |= 2 }
        if shortcuts & 12 != 0 { mask |= 4 }
        if shortcuts & 48 != 0 { mask |= 8 }
        if capsLock { mask |= 16 }
        return mask
    }

    /// Starts with every modifier released.
    public init() {}

    /// Returns one terminal byte, ignoring unknown codes, short reports and non-key events.
    public mutating func receive(_ event: Span<UInt8>) -> UInt8? {
        guard event.count == Self.eventSize else { return nil }
        // EV_KEY, codes below 256 and values 0...2 all fit in their low byte.
        // Check the high bytes too, so e.g. a pointer button cannot alias a letter.
        guard event[0] == 1, event[1] == 0, event[3] == 0,
            event[4] <= 2, event[5] == 0, event[6] == 0, event[7] == 0
        else { return nil }

        let code = event[2]
        let value = event[4]
        switch code {
        case 42, 54:
            Self.update(&shifts, bit: code == 42 ? 0 : 1, value: value)
        case 29, 97, 56, 100, 125, 126:
            let bit: UInt8 =
                switch code {
                case 29: 0
                case 97: 1
                case 56: 2
                case 100: 3
                case 125: 4
                default: 5
                }
            Self.update(&shortcuts, bit: bit, value: value)
        case 58:
            if value == 1 { capsLock.toggle() }
        default:
            if value != 0 && shortcuts == 0 { return ascii(for: code) }
            if value == 1 { return control(for: code) }
        }
        return nil
    }

    /// The two combinations of Control alone with a letter that the console acts on. The others have no
    /// meaning there yet. A held key acts once.
    private func control(for code: UInt8) -> UInt8? {
        guard shortcuts & ~Self.controls == 0 else { return nil }
        switch code {
        case 46: return Self.interrupt
        case 32: return Self.endOfInput
        default: return nil
        }
    }

    /// A repeat (2) never changes a modifier.
    private static func update(_ flags: inout UInt8, bit: UInt8, value: UInt8) {
        if value == 1 { flags |= 1 << bit }
        if value == 0 { flags &= ~(1 << bit) }
    }

    /// Printable keys occupy contiguous runs within each physical row.
    private func ascii(for code: UInt8) -> UInt8? {
        let shifted = shifts != 0
        let uppercase = shifted != capsLock
        switch code {
        case 2...13: return Self.key(code - 2, in: shifted ? "!@#$%^&*()_+" : "1234567890-=")
        case 14: return 8
        case 16...25: return Self.key(code - 16, in: uppercase ? "QWERTYUIOP" : "qwertyuiop")
        case 26...27: return Self.key(code - 26, in: shifted ? "{}" : "[]")
        case 28, 96: return UInt8(ascii: "\r")
        case 30...38: return Self.key(code - 30, in: uppercase ? "ASDFGHJKL" : "asdfghjkl")
        case 39...41: return Self.key(code - 39, in: shifted ? ":\"~" : ";'`")
        case 43: return shifted ? UInt8(ascii: "|") : UInt8(ascii: "\\")
        case 44...50: return Self.key(code - 44, in: uppercase ? "ZXCVBNM" : "zxcvbnm")
        case 51...53: return Self.key(code - 51, in: shifted ? "<>?" : ",./")
        case 57: return UInt8(ascii: " ")
        default: return nil
        }
    }

    /// Each row consists entirely of single-byte characters.
    private static func key(_ offset: UInt8, in row: String) -> UInt8 {
        row.utf8Span.span[Int(offset)]
    }
}
