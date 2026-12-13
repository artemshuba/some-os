/// A program a box can run, read from the bytes of an ELF executable: where it starts, and the
/// segments to load.
///
/// It accepts only what a box can run as it is: a 64-bit little-endian AArch64 executable, linked
/// at its addresses, with no dynamic linking. Each loadable segment starts on a page, lies inside the
/// box's program area, has no more bytes in the file than in memory, is never both writable and
/// executable, and leaves the page of the one before it alone; the entry point is in an executable
/// segment. Anything else is refused with an ``ELFError`` before a page is mapped.
///
/// The format's numbers are the System V ABI's, as LLVM declares them in `BinaryFormat/ELF.h`
/// (checked in the Swift 6.4.3 source archive's copy, `include/swift/RemoteInspection/
/// RuntimeHeaders/llvm/BinaryFormat/ELF.h`); `EM_AARCH64` is Arm's.
public struct ELFImage: Equatable, Sendable {
    // MARK: - The file header, Elf64_Ehdr

    /// The four bytes every ELF file starts with, 0x7f, "E", "L", "F", read as one little-endian
    /// word.
    private static let magic: UInt32 = 0x464c_457f

    /// Where the class, data encoding and version bytes are in the identification (`EI_CLASS`,
    /// `EI_DATA`, `EI_VERSION`).
    private static let classOffset = 4
    private static let encodingOffset = 5
    private static let identificationVersionOffset = 6

    /// The values a box accepts: `ELFCLASS64`, `ELFDATA2LSB`, and `EV_CURRENT` in both version
    /// fields.
    private static let sixtyFourBitClass: UInt8 = 2
    private static let littleEndianEncoding: UInt8 = 1
    private static let currentVersion: UInt32 = 1

    /// The offsets of `e_type`, `e_machine`, `e_version`, `e_entry`, `e_phoff`, `e_phentsize` and
    /// `e_phnum` in `Elf64_Ehdr`, and its size.
    private static let typeOffset = 16
    private static let machineOffset = 18
    private static let versionOffset = 20
    private static let entryOffset = 24
    private static let programHeaderTableOffset = 32
    private static let programHeaderSizeOffset = 54
    private static let programHeaderCountOffset = 56
    private static let fileHeaderByteCount = 64

    /// `ET_EXEC`, an executable linked at its addresses, and `EM_AARCH64`.
    private static let executableType: UInt16 = 2
    private static let aarch64Machine: UInt16 = 183

    // MARK: - A program header, Elf64_Phdr

    /// The size of `Elf64_Phdr`, and the offsets of `p_type`, `p_flags`, `p_offset`, `p_vaddr`,
    /// `p_filesz` and `p_memsz` in it.
    private static let programHeaderByteCount = 56
    private static let segmentTypeOffset = 0
    private static let segmentFlagsOffset = 4
    private static let segmentFileOffsetOffset = 8
    private static let segmentAddressOffset = 16
    private static let segmentFileSizeOffset = 32
    private static let segmentMemorySizeOffset = 40

    /// `PT_LOAD`, a segment to map; `PT_DYNAMIC` and `PT_INTERP`, which ask for dynamic linking.
    private static let loadType: UInt32 = 1
    private static let dynamicType: UInt32 = 2
    private static let interpreterType: UInt32 = 3

    /// `PF_X` and `PF_W`, the segment's execute and write permissions.
    private static let executableFlag: UInt32 = 1
    private static let writableFlag: UInt32 = 2

    // MARK: - The image

    /// Where the program starts.
    public let entry: VirtualAddress

    /// The segments to load, lowest first, none empty.
    public let segments: [ELFSegment]

    /// The first page above the last segment, where the program's heap may start.
    public var end: VirtualAddress {
        let last = segments[segments.count - 1].addresses.upperBound.rawValue
        return VirtualAddress(PageGeometry.roundUp(last) ?? last)
    }

    /// The program in `bytes`, to be loaded inside `area`.
    ///
    /// - Throws: the ``ELFError`` that says what about the bytes a box cannot run.
    public init<Bytes: ByteSource>(reading bytes: Bytes, within area: Range<VirtualAddress>) throws(ELFError) {
        try Self.checkIdentification(of: bytes)
        try Self.checkFileHeader(of: bytes)

        var segments: [ELFSegment] = []

        for headerOffset in try Self.programHeaderOffsets(in: bytes) {
            guard let segment = try Self.segment(at: headerOffset, in: bytes, within: area) else {
                continue
            }

            if let previous = segments.last,
                segment.addresses.lowerBound.rawValue < PageGeometry.roundUp(previous.addresses.upperBound.rawValue)
                    ?? .max
            {
                throw .overlappingSegments
            }

            segments.append(segment)
        }

        guard !segments.isEmpty else {
            throw .noSegments
        }

        let entry = VirtualAddress(bytes.littleEndian(UInt64.self, at: Self.entryOffset))

        guard segments.contains(where: { $0.use == .boxCode && $0.addresses.contains(entry) }) else {
            throw .entryOutsideCode
        }

        self.entry = entry
        self.segments = segments
    }

    // MARK: - Reading the headers

    /// Checks the magic, the class, the encoding and the identification's version.
    private static func checkIdentification<Bytes: ByteSource>(of bytes: Bytes) throws(ELFError) {
        guard bytes.byteCount >= fileHeaderByteCount else {
            throw hasMagic(bytes) ? .truncated : .notELF
        }

        guard hasMagic(bytes) else {
            throw .notELF
        }

        guard bytes.byte(at: classOffset) == sixtyFourBitClass,
            bytes.byte(at: encodingOffset) == littleEndianEncoding,
            UInt32(bytes.byte(at: identificationVersionOffset)) == currentVersion
        else {
            throw .unsupportedFormat
        }
    }

    /// Whether `bytes` start with the ELF magic.
    private static func hasMagic<Bytes: ByteSource>(_ bytes: Bytes) -> Bool {
        bytes.byteCount >= MemoryLayout<UInt32>.size && bytes.littleEndian(UInt32.self, at: 0) == magic
    }

    /// Checks the version, the machine, the type and the size of a program header.
    private static func checkFileHeader<Bytes: ByteSource>(of bytes: Bytes) throws(ELFError) {
        guard bytes.littleEndian(UInt32.self, at: versionOffset) == currentVersion,
            Int(bytes.littleEndian(UInt16.self, at: programHeaderSizeOffset)) == programHeaderByteCount
        else {
            throw .unsupportedFormat
        }

        guard bytes.littleEndian(UInt16.self, at: machineOffset) == aarch64Machine else {
            throw .notAArch64
        }

        guard bytes.littleEndian(UInt16.self, at: typeOffset) == executableType else {
            throw .notExecutable
        }
    }

    /// The offset of every program header, once the whole table is known to lie inside `bytes`.
    private static func programHeaderOffsets<Bytes: ByteSource>(in bytes: Bytes) throws(ELFError) -> StrideTo<Int> {
        let tableOffset = bytes.littleEndian(UInt64.self, at: programHeaderTableOffset)
        let count = Int(bytes.littleEndian(UInt16.self, at: programHeaderCountOffset))
        let tableByteCount = UInt64(count * programHeaderByteCount)

        guard tableOffset <= UInt64(bytes.byteCount), tableByteCount <= UInt64(bytes.byteCount) - tableOffset else {
            throw .truncated
        }

        let start = Int(tableOffset)
        return stride(from: start, to: start + Int(tableByteCount), by: programHeaderByteCount)
    }

    /// The segment the program header at `offset` describes; nil for a header that loads nothing.
    private static func segment<Bytes: ByteSource>(
        at offset: Int, in bytes: Bytes, within area: Range<VirtualAddress>
    ) throws(ELFError) -> ELFSegment? {
        let type = bytes.littleEndian(UInt32.self, at: offset + segmentTypeOffset)

        guard type != dynamicType, type != interpreterType else {
            throw .needsDynamicLinking
        }

        guard type == loadType else {
            return nil
        }

        let memoryByteCount = bytes.littleEndian(UInt64.self, at: offset + segmentMemorySizeOffset)
        let fileByteCount = bytes.littleEndian(UInt64.self, at: offset + segmentFileSizeOffset)

        // Before an empty segment is skipped: one that loads nothing has no file bytes either.
        guard fileByteCount <= memoryByteCount else {
            throw .segmentLargerInFile
        }

        guard memoryByteCount > 0 else {
            return nil
        }

        let flags = bytes.littleEndian(UInt32.self, at: offset + segmentFlagsOffset)
        let address = bytes.littleEndian(UInt64.self, at: offset + segmentAddressOffset)
        let fileOffset = bytes.littleEndian(UInt64.self, at: offset + segmentFileOffsetOffset)

        guard flags & executableFlag == 0 || flags & writableFlag == 0 else {
            throw .writableAndExecutable
        }

        guard PageGeometry.isPageAligned(address) else {
            throw .misalignedSegment
        }

        guard address >= area.lowerBound.rawValue, address < area.upperBound.rawValue,
            memoryByteCount <= area.upperBound.rawValue - address
        else {
            throw .segmentOutsideArea
        }

        guard fileOffset <= UInt64(bytes.byteCount), fileByteCount <= UInt64(bytes.byteCount) - fileOffset else {
            throw .truncated
        }

        return ELFSegment(
            addresses: VirtualAddress(address)..<VirtualAddress(address + memoryByteCount),
            fileBytes: Int(fileOffset)..<Int(fileOffset + fileByteCount),
            use: use(forFlags: flags))
    }

    /// What a box may do with a segment's pages: run them if it is executable, write them if it is
    /// writable, read them otherwise.
    private static func use(forFlags flags: UInt32) -> MemoryUse {
        if flags & executableFlag != 0 {
            return .boxCode
        }

        return flags & writableFlag != 0 ? .boxData : .boxConstants
    }
}
