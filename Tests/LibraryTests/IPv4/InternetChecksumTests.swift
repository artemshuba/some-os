import Testing

@testable import IPv4

struct InternetChecksumTests {
    private static func checksum(_ parts: [UInt8]...) -> UInt16 {
        var checksum = InternetChecksum()

        for part in parts {
            checksum.add(part.span)
        }

        return checksum.value
    }

    @Test func theSumIsTheOneOfTheStandardsExample() {
        // RFC 1071, section 3: the words sum to ddf2.
        let bytes: [UInt8] = [0x00, 0x01, 0xf2, 0x03, 0xf4, 0xf5, 0xf6, 0xf7]

        #expect(Self.checksum(bytes) == ~0xddf2)
        #expect(Self.checksum(Array(bytes[..<4]), Array(bytes[4...])) == ~0xddf2, "in two parts")
    }

    @Test func anOddLastByteCountsAsIfAZeroFollowed() {
        #expect(Self.checksum([0x12, 0x34, 0x56]) == Self.checksum([0x12, 0x34, 0x56, 0x00]))
    }

    @Test func carriesAreAddedUntilNoneIsLeft() {
        // ffff + ffff + 0001 = 1ffff, whose carry makes another one.
        #expect(Self.checksum([0xff, 0xff, 0xff, 0xff, 0x00, 0x01]) == ~0x0001)
    }

    @Test(arguments: [0, 1, 2, 20, 1499, 1500])
    func anotherWayOfSummingAgrees(byteCount: Int) {
        let bytes = SamplePackets.data(byteCount)
        let expected = SamplePackets.checksum(bytes)

        #expect(Self.checksum(bytes) == UInt16(expected[0]) << 8 | UInt16(expected[1]))
    }
}
