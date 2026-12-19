import Testing

@testable import TCP

struct SegmentHeaderTests {
    /// A sound segment with an option, every bit this library reads but the reset, and data.
    private static let segment = SampleSegment(
        sequence: 0x0102_0304, acknowledgment: 0xfffe_fdfc, bits: [.synchronize, .acknowledge, .push, .finish],
        window: 0xabcd, checksum: 0x1234, options: SampleSegment.maximumSegmentSize(1460),
        payload: SampleSegment.data(9))

    private static func header(_ options: [UInt8]) throws -> SegmentHeader {
        try SegmentHeader(in: SampleSegment(options: options, payload: [1, 2]).bytes.span)
    }

    @Test func aHeaderReadsBackFromItsFields() throws {
        let header = try SegmentHeader(in: Self.segment.bytes.span)

        #expect(header.sourcePort == 50_000)
        #expect(header.destinationPort == 8_080)
        #expect(header.sequence.rawValue == 0x0102_0304)
        #expect(header.acknowledgment?.rawValue == 0xfffe_fdfc)
        #expect(header.flags == [.synchronize, .push, .finish])
        #expect(header.window == 0xabcd)
        #expect(header.maximumSegmentSize == 1460)
        #expect(header.payload == 24..<33)
        #expect(header.sequenceCount == 11, "nine bytes, a SYN and a FIN")
    }

    @Test func anAcknowledgmentNumberCountsOnlyWithItsBit() throws {
        var segment = Self.segment
        segment.bits = [.synchronize, .urgent]
        let header = try SegmentHeader(in: segment.bytes.span)

        #expect(header.acknowledgment == nil)
        #expect(header.flags == .synchronize, "the urgent bit is ignored")
    }

    @Test func aHeaderCutShortAnywhereIsRefused() {
        let bytes = Self.segment.bytes

        for count in 0..<24 {
            #expect(throws: SegmentError.truncated, "\(count) bytes") {
                try SegmentHeader(in: bytes.span.extracting(0..<count))
            }
        }
    }

    @Test(arguments: 0..<5)
    func aHeaderShorterThanItsFieldsIsRefused(wordCount: Int) {
        var bytes = Self.segment.bytes
        bytes[12] = UInt8(wordCount << 4)

        #expect(throws: SegmentError.invalidLength) { try SegmentHeader(in: bytes.span) }
    }

    @Test func unknownOptionsArePassedOver() throws {
        let size = SampleSegment.maximumSegmentSize(536)

        #expect(try Self.header([]).maximumSegmentSize == nil)
        #expect(try Self.header([1, 1, 4, 2] + size).maximumSegmentSize == 536)
        #expect(try Self.header([3, 3, 7, 1] + size).maximumSegmentSize == 536)
        #expect(try Self.header([0, 2, 0, 0]).maximumSegmentSize == nil, "nothing counts past the end")
        #expect(try Self.header([8, 6, 2, 4, 5, 0, 1, 1]).maximumSegmentSize == nil, "its bytes are no option")
    }

    @Test(
        arguments: [
            [8, 0, 0, 0], [8, 1, 0, 0], [8, 5, 0, 0], [1, 1, 1, 8], [2, 3, 5, 0], [2, 2, 1, 1],
        ] as [[UInt8]])
    func anOptionOfAnImpossibleLengthIsRefused(options: [UInt8]) {
        #expect(throws: SegmentError.invalidOption) { try Self.header(options) }
    }

    @Test func aWrittenHeaderIsTheOneAnotherHostWouldWrite() {
        let header = SegmentHeader(
            from: 8_080, to: 50_000, sequence: SequenceNumber(rawValue: 0xfffe_fdfc),
            acknowledgment: SequenceNumber(rawValue: 0x0102_0304), flags: [.synchronize], window: 5840,
            maximumSegmentSize: 1460)
        var bytes = [UInt8](repeating: 0xee, count: 24)
        var span = bytes.mutableSpan
        header.store(into: &span)

        let expected = SampleSegment(
            sourcePort: 8_080, destinationPort: 50_000, sequence: 0xfffe_fdfc, acknowledgment: 0x0102_0304,
            bits: [.synchronize, .acknowledge], window: 5840, options: SampleSegment.maximumSegmentSize(1460))
        #expect(bytes == expected.bytes)
    }

    @Test func aRefusalTakesItsNumberFromWhatWasAcknowledged() throws {
        let header = try SegmentHeader(in: Self.segment.bytes.span)
        let refusal = try #require(header.refusal())

        #expect(refusal.sourcePort == 8_080)
        #expect(refusal.destinationPort == 50_000)
        #expect(refusal.sequence.rawValue == 0xfffe_fdfc)
        #expect(refusal.acknowledgment == nil)
        #expect(refusal.flags == .reset)
    }

    @Test func aRefusalAcknowledgesAllOfASegmentThatAcknowledgedNothing() throws {
        var segment = Self.segment
        segment.bits = [.synchronize, .finish]
        let refusal = try #require(try SegmentHeader(in: segment.bytes.span).refusal())

        #expect(refusal.sequence.rawValue == 0)
        #expect(refusal.acknowledgment?.rawValue == 0x0102_0304 + 11)
        #expect(refusal.flags == .reset)
    }

    @Test func aResetIsNeverAnswered() throws {
        let reset = SampleSegment(sequence: 5, bits: [.reset, .acknowledge])

        #expect(try SegmentHeader(in: reset.bytes.span).refusal() == nil)
    }
}
