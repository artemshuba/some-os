import Support

/// Builds small ELF executables, well-formed or deliberately broken, for ``ELFImageTests``.
///
/// The layout is the one `ld.lld` writes for a box: the file header, the program headers right after
/// it, then each segment's file bytes on a page of the file. Every field can be set, so a test can
/// break one thing at a time. The numbers are the System V ABI's (`Elf64_Ehdr`, `Elf64_Phdr`).
struct ELFImageBuilder {
    /// A built file: the bytes the reader reads, which a test may change first.
    struct File: ByteSource {
        var bytes: [UInt8]

        var byteCount: Int {
            bytes.count
        }

        /// The byte at `offset`. Traps outside the file, so a reader that reads past its checks
        /// crashes the test.
        func byte(at offset: Int) -> UInt8 {
            bytes[offset]
        }

        /// Replaces the bytes at `offset` with `value`, little-endian.
        mutating func set<Value: FixedWidthInteger>(_ value: Value, at offset: Int) {
            for index in 0..<MemoryLayout<Value>.size {
                bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8))
            }
        }
    }

    /// One program header.
    struct Segment {
        var type: UInt32 = ELFImageBuilder.loadType
        var flags: UInt32
        var address: UInt64
        var fileByteCount: UInt64
        var memoryByteCount: UInt64

        /// Where its bytes are in the file; nil puts them on the next free page of the file.
        var fileOffset: UInt64? = nil
    }

    /// `PT_LOAD`, and the flags `PF_X`, `PF_W` and `PF_R`.
    static let loadType: UInt32 = 1
    static let executable: UInt32 = 1
    static let writable: UInt32 = 2
    static let readable: UInt32 = 4

    /// The sizes of the two headers, and of a page.
    static let fileHeaderByteCount = 64
    static let programHeaderByteCount = 56
    static let pageByteCount = 4096

    /// The offsets of the file header's fields a test changes.
    static let classOffset = 4
    static let typeOffset = 16
    static let machineOffset = 18
    static let entryOffset = 24
    static let programHeaderCountOffset = 56

    /// The start of a box's program area.
    static let base: UInt64 = 0x80_0000_0000

    /// Where the program starts.
    var entry: UInt64 = base

    /// The program headers, in order.
    var segments: [Segment] = [
        Segment(flags: readable | executable, address: base, fileByteCount: 16, memoryByteCount: 16),
        Segment(flags: readable | writable, address: base + 0x1000, fileByteCount: 8, memoryByteCount: 0x1800),
    ]

    /// The file: the headers, then each segment's bytes, filled with its index plus one.
    func build() -> File {
        let headersEnd = Self.fileHeaderByteCount + segments.count * Self.programHeaderByteCount
        var nextPage = (headersEnd + Self.pageByteCount - 1) / Self.pageByteCount * Self.pageByteCount
        var offsets: [UInt64] = []

        for segment in segments {
            offsets.append(segment.fileOffset ?? UInt64(nextPage))
            nextPage += (Int(segment.fileByteCount) + Self.pageByteCount - 1) / Self.pageByteCount * Self.pageByteCount
        }

        var file = File(bytes: [UInt8](repeating: 0, count: max(nextPage, headersEnd)))
        writeFileHeader(into: &file)

        for (index, segment) in segments.enumerated() {
            let header = Self.fileHeaderByteCount + index * Self.programHeaderByteCount
            file.set(segment.type, at: header)
            file.set(segment.flags, at: header + 4)
            file.set(offsets[index], at: header + 8)
            file.set(segment.address, at: header + 16)
            file.set(segment.address, at: header + 24)
            file.set(segment.fileByteCount, at: header + 32)
            file.set(segment.memoryByteCount, at: header + 40)
            file.set(UInt64(Self.pageByteCount), at: header + 48)

            let start = Int(offsets[index])
            let end = min(start + Int(segment.fileByteCount), file.bytes.count)

            for offset in start..<max(start, end) {
                file.bytes[offset] = UInt8(index + 1)
            }
        }

        return file
    }

    /// The identification and the file header: a 64-bit little-endian AArch64 executable.
    private func writeFileHeader(into file: inout File) {
        file.bytes.replaceSubrange(0..<4, with: [0x7f, 0x45, 0x4c, 0x46])
        file.bytes[Self.classOffset] = 2
        file.bytes[5] = 1
        file.bytes[6] = 1
        file.set(UInt16(2), at: Self.typeOffset)
        file.set(UInt16(183), at: Self.machineOffset)
        file.set(UInt32(1), at: 20)
        file.set(entry, at: Self.entryOffset)
        file.set(UInt64(Self.fileHeaderByteCount), at: 32)
        file.set(UInt16(Self.fileHeaderByteCount), at: 52)
        file.set(UInt16(Self.programHeaderByteCount), at: 54)
        file.set(UInt16(segments.count), at: Self.programHeaderCountOffset)
    }
}
