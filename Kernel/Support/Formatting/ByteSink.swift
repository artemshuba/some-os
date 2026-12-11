/// Something bytes can be appended to: a serial port on a machine, a console window when hosted,
/// an array in a test.
///
/// This is the console interface between the portable kernel and the layer below it. Code that
/// writes text takes its sink as a generic parameter, `<Sink: ByteSink & ~Copyable>`, never as
/// `any ByteSink`: Embedded Swift has no existential containers for such a protocol, and a generic
/// call is specialized for the concrete sink, so each byte reaches the device with a direct call.
/// A sink may be `~Copyable`, because a device driver that owns its registers is.
///
/// - Context: The formatting methods run in any context. They allocate nothing, keep no buffer and
///   touch no global state; whatever `write(_:)` does is all they do.
public protocol ByteSink: ~Copyable {
    /// Appends one byte.
    mutating func write(_ byte: UInt8)
}

extension ByteSink where Self: ~Copyable {
    /// The base of decimal notation.
    ///
    /// A protocol extension cannot hold a stored constant, so this is a computed property.
    private static var decimalRadix: UInt8 { 10 }

    /// How many bits one hexadecimal digit stands for.
    private static var bitsPerHexDigit: Int { 4 }

    /// The bits of one hexadecimal digit, in the lowest position.
    private static var hexDigitMask: UInt8 { 0x0F }

    /// The value of the first digit written as a letter: "a" stands for ten.
    private static var firstLetterDigitValue: UInt8 { 10 }

    /// Appends the bytes of a string literal.
    public mutating func write(_ text: StaticString) {
        // The buffer is the literal's own storage in the image's read-only data, or a copy of a
        // single scalar on the stack; either is valid for the closure's whole duration, and the
        // loop reads exactly the buffer's count of bytes.
        text.withUTF8Buffer { bytes in
            for unsafe byte in unsafe bytes {
                write(byte)
            }
        }
    }

    /// Appends a number in base ten: "0", "42", "-9223372036854775808". No padding, no separators.
    public mutating func write<Value: BinaryInteger>(decimal value: Value) {
        // Working on the magnitude keeps the most negative value of a signed type in range.
        if value < 0 {
            write("-")
        }

        let radix = Value.Magnitude(Self.decimalRadix)
        var remainder = value.magnitude

        // Find the place of the leading digit. Comparing the quotient, rather than multiplying the
        // place first, keeps the place from overflowing near the type's maximum.
        var place: Value.Magnitude = 1
        while remainder / place >= radix {
            place *= radix
        }

        // Emit one digit per place, from the leading one down to the units.
        while place > 0 {
            let digit = remainder / place
            write(Self.asciiDigit(UInt8(truncatingIfNeeded: digit)))
            remainder -= digit * place
            place /= radix
        }
    }

    /// Appends "0x" and every hexadecimal digit of the value's width, lower case: two digits for a
    /// `UInt8`, eight for a `UInt32`, sixteen for a `UInt64`.
    public mutating func write<Value: FixedWidthInteger & UnsignedInteger>(hex value: Value) {
        write("0x")

        // A width that is not a whole number of digits gets one more, partial, leading digit.
        let digitCount = (Value.bitWidth + Self.bitsPerHexDigit - 1) / Self.bitsPerHexDigit

        for digitIndex in (0..<digitCount).reversed() {
            let shifted = value >> (digitIndex * Self.bitsPerHexDigit)
            let digit = UInt8(truncatingIfNeeded: shifted) & Self.hexDigitMask
            write(Self.asciiDigit(digit))
        }
    }

    /// The ASCII character for one digit of a base up to sixteen: "0" to "9", then "a" to "f".
    private static func asciiDigit(_ digit: UInt8) -> UInt8 {
        if digit < firstLetterDigitValue {
            return UInt8(ascii: "0") + digit
        }

        return UInt8(ascii: "a") + (digit - firstLetterDigitValue)
    }
}
