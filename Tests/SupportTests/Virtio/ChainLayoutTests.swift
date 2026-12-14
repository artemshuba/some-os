import Support
import Testing

struct ChainLayoutTests {
    /// A segment the device reads: `byteCount` bytes at `offset` of buffer `buffer`.
    private static func read(_ buffer: Int, _ offset: Int, _ byteCount: Int) -> ChainSegment {
        ChainSegment(buffer: buffer, offset: offset, byteCount: byteCount, deviceWrites: false)
    }

    /// A segment the device writes: `byteCount` bytes at `offset` of buffer `buffer`.
    private static func write(_ buffer: Int, _ offset: Int, _ byteCount: Int) -> ChainSegment {
        ChainSegment(buffer: buffer, offset: offset, byteCount: byteCount, deviceWrites: true)
    }

    /// What ``ChainLayout/check(_:bufferByteCounts:)`` says of `segments` over `bufferByteCounts`:
    /// nil when it accepts them.
    private static func refusal(_ segments: [ChainSegment], _ bufferByteCounts: [Int]) -> ChainRefusal? {
        do {
            try ChainLayout.check(segments, bufferByteCounts: bufferByteCounts)
            return nil
        } catch {
            return error
        }
    }

    @Test func aBlockReadSharesItsCommandPageBetweenHeaderAndStatus() {
        let segments = [Self.read(0, 0, 16), Self.write(1, 0, 4096), Self.write(0, 16, 1)]

        #expect(Self.refusal(segments, [4096, 4096]) == nil)
        #expect(ChainLayout.writableByteCount(of: segments) == 4097)
    }

    @Test func oneBufferMayGiveTwoWritableHalves() {
        #expect(Self.refusal([Self.write(0, 0, 2048), Self.write(0, 2048, 2048)], [4096]) == nil)
    }

    @Test func aReadableSegmentAfterAWritableOneIsRefused() {
        #expect(Self.refusal([Self.write(1, 0, 512), Self.read(0, 0, 16)], [4096, 4096]) == .readableAfterWritable)
    }

    @Test func aWritableSegmentOverlappingAnotherIsRefused() {
        #expect(Self.refusal([Self.read(0, 0, 16), Self.write(0, 8, 1)], [4096]) == .overlappingWrite)
        #expect(Self.refusal([Self.write(0, 0, 100), Self.write(0, 99, 1)], [4096]) == .overlappingWrite)
    }

    @Test func readableSegmentsMayOverlap() {
        #expect(Self.refusal([Self.read(0, 0, 16), Self.read(0, 8, 16)], [4096]) == nil)
    }

    @Test func segmentsTouchingEndToEndDoNotOverlap() {
        #expect(Self.refusal([Self.read(0, 0, 16), Self.write(0, 16, 1)], [4096]) == nil)
    }

    @Test func aSegmentOutsideItsBufferIsRefused() {
        #expect(Self.refusal([Self.write(0, 4000, 97)], [4096]) == .outsideBuffer)
        #expect(Self.refusal([Self.write(0, -1, 1)], [4096]) == .outsideBuffer)
        #expect(Self.refusal([Self.write(0, Int.max, 2)], [4096]) == .outsideBuffer)
    }

    @Test func anEmptySegmentOrAnUnknownBufferIsRefused() {
        #expect(Self.refusal([Self.write(0, 0, 0)], [4096]) == .emptySegment)
        #expect(Self.refusal([Self.write(1, 0, 1)], [4096]) == .unknownBuffer)
    }

    @Test func aRequestWithNothingOrTooMuchIsRefused() {
        let tooManySegments = (0..<9).map { Self.write(0, $0, 1) }

        #expect(Self.refusal([], [4096]) == .noSegment)
        #expect(Self.refusal(tooManySegments, [4096]) == .tooManySegments)
        #expect(Self.refusal([Self.write(0, 0, 1)], [4096, 4096, 4096, 4096, 4096]) == .tooManyBuffers)
    }

    @Test func aBufferNoSegmentUsesIsRefused() {
        #expect(Self.refusal([Self.write(0, 0, 1)], [4096, 4096]) == .unusedBuffer)
    }
}
