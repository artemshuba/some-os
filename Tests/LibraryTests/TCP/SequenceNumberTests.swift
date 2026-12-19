import TCP
import Testing

struct SequenceNumberTests {
    @Test func numbersGoRoundPastTheLast() {
        let last = SequenceNumber(rawValue: .max)

        #expect(last.advanced(by: 1) == SequenceNumber(rawValue: 0))
        #expect(SequenceNumber(rawValue: 0).advanced(by: -1) == last)
        #expect(last.advanced(by: 1461) == SequenceNumber(rawValue: 1460))
    }

    @Test(arguments: [0, 1, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff] as [UInt32])
    func anOffsetSaysWhichOfTwoComesFirst(start: UInt32) {
        let number = SequenceNumber(rawValue: start)

        for distance in [0, 1, 65_535, Int(Int32.max)] {
            #expect(number.advanced(by: distance).offset(from: number) == distance)
            #expect(number.offset(from: number.advanced(by: distance)) == -distance)
        }
    }
}
