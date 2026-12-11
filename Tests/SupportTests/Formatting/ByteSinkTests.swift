import Support
import Testing

/// The text and number formatting every ``ByteSink`` gets: string literals, decimal and hexadecimal.
struct ByteSinkTests {
    /// A sink that keeps every byte, the way a test reads what a console would have shown.
    private struct Recorder: ByteSink {
        var bytes: [UInt8] = []

        /// The recorded bytes read as UTF-8 text.
        var text: String {
            String(decoding: bytes, as: UTF8.self)
        }

        mutating func write(_ byte: UInt8) {
            bytes.append(byte)
        }
    }

    /// A sink that cannot be copied, like a driver that owns its device's registers.
    private struct UniqueRecorder: ~Copyable, ByteSink {
        var bytes: [UInt8] = []

        mutating func write(_ byte: UInt8) {
            bytes.append(byte)
        }
    }

    // MARK: - Decimal

    @Test func zeroIsWrittenAsASingleDigit() {
        var sink = Recorder()

        sink.write(decimal: 0)

        #expect(sink.text == "0", "zero has one digit and no sign")
    }

    @Test func aPositiveNumberIsWrittenWithoutPaddingOrSign() {
        var sink = Recorder()

        sink.write(decimal: 42 as UInt8)

        #expect(sink.text == "42", "only the significant digits appear")
    }

    @Test func aNumberJustBelowAPowerOfTenKeepsAllItsDigits() {
        var sink = Recorder()

        sink.write(decimal: 999 as UInt16)

        #expect(sink.text == "999", "three nines, no rounding up to the next place")
    }

    @Test func theLargestSignedValueIsWrittenInFull() {
        var sink = Recorder()

        sink.write(decimal: Int64.max)

        #expect(sink.text == "9223372036854775807", "all nineteen digits of 2^63 - 1, with no sign")
    }

    @Test func theLargestUnsignedValueIsWrittenInFull() {
        var sink = Recorder()

        sink.write(decimal: UInt64.max)

        #expect(sink.text == "18446744073709551615", "all twenty digits of 2^64 - 1")
    }

    @Test func aNegativeNumberIsWrittenWithItsSign() {
        var sink = Recorder()

        sink.write(decimal: -9 as Int32)

        #expect(sink.text == "-9", "a minus sign, then the magnitude")
    }

    @Test func theMostNegativeValueIsWrittenWithItsSign() {
        var sink = Recorder()

        sink.write(decimal: Int64.min)

        #expect(sink.text == "-9223372036854775808", "the magnitude of Int64.min does not fit in Int64")
    }

    @Test func theMostNegativeByteIsWrittenWithItsSign() {
        var sink = Recorder()

        sink.write(decimal: Int8.min)

        #expect(sink.text == "-128", "the magnitude of Int8.min does not fit in Int8")
    }

    @Test func aPowerOfTenKeepsItsTrailingZeros() {
        var sink = Recorder()

        sink.write(decimal: 1_000_000 as UInt32)

        #expect(sink.text == "1000000", "a one followed by six zeros")
    }

    // MARK: - Hexadecimal

    @Test func aByteIsWrittenAsTwoHexDigits() {
        var sink = Recorder()

        sink.write(hex: 0x0a as UInt8)

        #expect(sink.text == "0x0a", "a UInt8 keeps its leading zero and uses lower case")
    }

    @Test func zeroIsWrittenWithEveryHexDigitOfItsWidth() {
        var sink = Recorder()

        sink.write(hex: 0 as UInt8)

        #expect(sink.text == "0x00", "zero still fills the two digits of a UInt8")
    }

    @Test func aHalfWordIsWrittenAsFourHexDigits() {
        var sink = Recorder()

        sink.write(hex: 0x1f as UInt16)

        #expect(sink.text == "0x001f", "a UInt16 is padded with zeros to its full width")
    }

    @Test func aWordIsWrittenAsEightHexDigits() {
        var sink = Recorder()

        sink.write(hex: 0xbeef as UInt32)

        #expect(sink.text == "0x0000beef", "a UInt32 is padded with zeros to its full width")
    }

    @Test func aDoubleWordIsWrittenAsSixteenHexDigits() {
        var sink = Recorder()

        sink.write(hex: 0x4020_0000 as UInt64)

        #expect(sink.text == "0x0000000040200000", "a UInt64 is padded with zeros to its full width")
    }

    @Test func everyHexDigitOfTheLargestValueIsALowerCaseLetter() {
        var sink = Recorder()

        sink.write(hex: UInt64.max)

        #expect(sink.text == "0xffffffffffffffff", "sixteen lower-case f digits")
    }

    @Test func hexDigitsAppearInTheirPositionalOrder() {
        var sink = Recorder()

        sink.write(hex: 0x0123_4567_89ab_cdef as UInt64)

        #expect(sink.text == "0x0123456789abcdef", "the most significant digit comes first")
    }

    // MARK: - Text

    @Test func aStringLiteralIsWrittenByteForByte() {
        var sink = Recorder()

        sink.write("SwiftOS: ")

        #expect(sink.text == "SwiftOS: ", "the literal's bytes, with nothing added")
    }

    @Test func aNonASCIILiteralIsWrittenAsItsUTF8Bytes() {
        var sink = Recorder()
        let accentedE: StaticString = "é"

        sink.write(accentedE)

        #expect(sink.bytes == [0xC3, 0xA9], "U+00E9 is two bytes in UTF-8")
    }

    @Test func anEmptyLiteralWritesNothing() {
        var sink = Recorder()

        sink.write("")

        #expect(sink.bytes.isEmpty, "an empty literal has no bytes to append")
    }

    @Test func consecutiveWritesAreAppendedInOrder() {
        var sink = Recorder()

        sink.write("at ")
        sink.write(hex: 0x10 as UInt8)
        sink.write(", ")
        sink.write(decimal: -1 as Int)

        #expect(sink.text == "at 0x10, -1", "each write continues where the previous one ended")
    }

    // MARK: - Ownership

    @Test func aSinkThatCannotBeCopiedReceivesEveryFormat() {
        var sink = UniqueRecorder()

        sink.write("n=")
        sink.write(decimal: 7 as UInt16)
        sink.write(" ")
        sink.write(hex: 0xff as UInt8)

        #expect(String(decoding: sink.bytes, as: UTF8.self) == "n=7 0xff", "a ~Copyable sink is written in place")
    }
}
