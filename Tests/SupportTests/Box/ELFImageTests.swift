import Support
import Testing

/// What the loader accepts from an ELF executable, and each thing it refuses before a page is
/// mapped.
struct ELFImageTests {
    private static let area = BoxLayout.programArea

    private static func read(_ file: ELFImageBuilder.File) throws(ELFError) -> ELFImage {
        try ELFImage(reading: file, within: area)
    }

    private static func refusal(of builder: ELFImageBuilder) -> ELFError? {
        do {
            _ = try read(builder.build())
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Accepted

    @Test func aCodeAndADataSegmentAreReadWithTheirUsesAndBytes() throws {
        let image = try Self.read(ELFImageBuilder().build())
        let base = ELFImageBuilder.base

        #expect(image.entry == VirtualAddress(base))
        #expect(
            image.segments == [
                ELFSegment(
                    addresses: VirtualAddress(base)..<VirtualAddress(base + 16), fileBytes: 4096..<4112, use: .boxCode),
                ELFSegment(
                    addresses: VirtualAddress(base + 0x1000)..<VirtualAddress(base + 0x2800), fileBytes: 8192..<8200,
                    use: .boxData),
            ])
        #expect(image.segments[1].pageCount == 2)
        #expect(image.end == VirtualAddress(base + 0x3000))
    }

    @Test func aReadOnlySegmentIsConstants() throws {
        var builder = ELFImageBuilder()
        builder.segments[1].flags = ELFImageBuilder.readable

        #expect(try Self.read(builder.build()).segments[1].use == .boxConstants)
    }

    @Test func emptyAndUnloadedHeadersAreSkipped() throws {
        var builder = ELFImageBuilder()
        builder.segments.append(
            .init(flags: 6, address: ELFImageBuilder.base + 0x4000, fileByteCount: 0, memoryByteCount: 0))
        builder.segments.append(
            .init(type: 0x6474_e551, flags: 6, address: 0, fileByteCount: 0, memoryByteCount: 0))

        #expect(try Self.read(builder.build()).segments.count == 2)
    }

    // MARK: - Refused: the file

    @Test func aFileShorterThanItsHeaderIsTruncatedOrNotELF() {
        let file = ELFImageBuilder().build()

        #expect(throws: ELFError.truncated) { try Self.read(.init(bytes: Array(file.bytes[0..<40]))) }
        #expect(throws: ELFError.notELF) { try Self.read(.init(bytes: [0x7f, 0x45])) }
    }

    @Test func aFileWithoutTheMagicIsNotELF() {
        var file = ELFImageBuilder().build()
        file.bytes[1] = 0x46

        #expect(throws: ELFError.notELF) { try Self.read(file) }
    }

    @Test func a32BitFileIsUnsupported() {
        var file = ELFImageBuilder().build()
        file.bytes[ELFImageBuilder.classOffset] = 1

        #expect(throws: ELFError.unsupportedFormat) { try Self.read(file) }
    }

    @Test func anotherMachineIsRefused() {
        var file = ELFImageBuilder().build()
        file.set(UInt16(62), at: ELFImageBuilder.machineOffset)

        #expect(throws: ELFError.notAArch64) { try Self.read(file) }
    }

    @Test func aSharedObjectIsNotAnExecutable() {
        var file = ELFImageBuilder().build()
        file.set(UInt16(3), at: ELFImageBuilder.typeOffset)

        #expect(throws: ELFError.notExecutable) { try Self.read(file) }
    }

    @Test func programHeadersPastTheEndAreTruncated() {
        var file = ELFImageBuilder().build()
        file.set(UInt16(1000), at: ELFImageBuilder.programHeaderCountOffset)

        #expect(throws: ELFError.truncated) { try Self.read(file) }
    }

    @Test func anInterpreterNeedsDynamicLinking() {
        var builder = ELFImageBuilder()
        builder.segments.append(.init(type: 3, flags: 4, address: 0, fileByteCount: 0, memoryByteCount: 0))

        #expect(Self.refusal(of: builder) == .needsDynamicLinking)
    }

    // MARK: - Refused: the segments

    @Test func noLoadableSegmentIsRefused() {
        var builder = ELFImageBuilder()
        builder.segments = []

        #expect(Self.refusal(of: builder) == .noSegments)
    }

    @Test func aWritableAndExecutableSegmentIsRefused() {
        var builder = ELFImageBuilder()
        builder.segments[0].flags = ELFImageBuilder.readable | ELFImageBuilder.writable | ELFImageBuilder.executable

        #expect(Self.refusal(of: builder) == .writableAndExecutable)
    }

    @Test func aSegmentOffAPageIsRefused() {
        var builder = ELFImageBuilder()
        builder.segments[1].address += 8

        #expect(Self.refusal(of: builder) == .misalignedSegment)
    }

    @Test func aSegmentOutsideTheAreaIsRefused() {
        var below = ELFImageBuilder()
        below.segments[1].address = 0x4020_0000
        var above = ELFImageBuilder()
        above.segments[1].address = BoxLayout.stack.lowerBound.rawValue
        var reaching = ELFImageBuilder()
        reaching.segments[1].memoryByteCount = BoxLayout.programArea.upperBound.rawValue

        #expect(Self.refusal(of: below) == .segmentOutsideArea)
        #expect(Self.refusal(of: above) == .segmentOutsideArea)
        #expect(Self.refusal(of: reaching) == .segmentOutsideArea)
    }

    @Test func moreFileBytesThanMemoryBytesAreRefused() {
        var builder = ELFImageBuilder()
        builder.segments[0].fileByteCount = 32

        #expect(Self.refusal(of: builder) == .segmentLargerInFile)
    }

    @Test func fileBytesForASegmentOfNoMemoryAreRefused() {
        var builder = ELFImageBuilder()
        builder.segments.append(
            .init(flags: 6, address: ELFImageBuilder.base + 0x4000, fileByteCount: 8, memoryByteCount: 0))

        #expect(Self.refusal(of: builder) == .segmentLargerInFile)
    }

    @Test func fileBytesPastTheEndAreTruncated() {
        var builder = ELFImageBuilder()
        builder.segments[1].fileOffset = 1 << 40

        #expect(Self.refusal(of: builder) == .truncated)
    }

    @Test func segmentsThatSharePageOrGoDownAreRefused() {
        var sharing = ELFImageBuilder()
        sharing.segments[0].memoryByteCount = 0x1001
        sharing.segments[0].fileByteCount = 16
        var descending = ELFImageBuilder()
        descending.segments.swapAt(0, 1)

        #expect(Self.refusal(of: sharing) == .overlappingSegments)
        #expect(Self.refusal(of: descending) == .overlappingSegments)
    }

    @Test func anEntryOutsideTheCodeIsRefused() {
        var inData = ELFImageBuilder()
        inData.entry = ELFImageBuilder.base + 0x1000
        var pastCode = ELFImageBuilder()
        pastCode.entry = ELFImageBuilder.base + 16

        #expect(Self.refusal(of: inData) == .entryOutsideCode)
        #expect(Self.refusal(of: pastCode) == .entryOutsideCode)
    }

    // MARK: - Reading

    @Test func aSliceReadsItsSegmentsBytesLittleEndian() {
        let file = ELFImageBuilder().build()
        let slice = ByteSlice(of: file, at: 8192..<8200)

        #expect(slice.byteCount == 8)
        #expect(slice.littleEndian(UInt64.self, at: 0) == 0x0202_0202_0202_0202)
        #expect(file.littleEndian(UInt16.self, at: ELFImageBuilder.machineOffset) == 183)
    }
}
