/// The smallest executables a box can run: one segment of code, read and executed, at the start of the program's
/// area. The numbers are the System V ABI's (`Elf64_Ehdr`, `Elf64_Phdr`).
enum SampleProgram {
    /// Where a box's programs start.
    private static let base: UInt64 = 0x80_0000_0000

    /// A page, and where the segment's bytes start in the file.
    private static let pageByteCount = 4096

    /// An executable whose segment has `pageCount` pages of the byte `filler`.
    static func bytes(pageCount: Int = 1, filler: UInt8 = 1) -> [UInt8] {
        let byteCount = UInt64(pageCount * pageByteCount)
        var file: [UInt8] = [0x7f, 0x45, 0x4c, 0x46, 2, 1, 1] + [UInt8](repeating: 0, count: 9)

        // The file header: an AArch64 executable that starts at `base`, with one program header after this one.
        append(UInt16(2), to: &file)
        append(UInt16(183), to: &file)
        append(UInt32(1), to: &file)
        append(base, to: &file)
        append(UInt64(64), to: &file)
        append(UInt64(0), to: &file)
        append(UInt32(0), to: &file)

        for value in [64, 56, 1, 0, 0, 0] as [UInt16] {
            append(value, to: &file)
        }

        // The program header: PT_LOAD, PF_R and PF_X.
        append(UInt32(1), to: &file)
        append(UInt32(5), to: &file)

        for value in [UInt64(pageByteCount), base, base, byteCount, byteCount, UInt64(pageByteCount)] {
            append(value, to: &file)
        }

        file += [UInt8](repeating: 0, count: pageByteCount - file.count)
        return file + [UInt8](repeating: filler, count: Int(byteCount))
    }

    /// Appends `value`, its least significant byte first.
    private static func append<Value: FixedWidthInteger>(_ value: Value, to file: inout [UInt8]) {
        for index in 0..<Value.bitWidth / UInt8.bitWidth {
            file.append(UInt8(truncatingIfNeeded: value >> (index * UInt8.bitWidth)))
        }
    }
}
