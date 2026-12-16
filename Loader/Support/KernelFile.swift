/// The fixed-address kernel subset of ELF64 (ELF gABI, chapters 4 and 5, AAELF64 §5).
/// All range checks finish before the first destination is touched.
/// - Context: Early boot. The input must remain immutable through the second pass.
enum KernelFile {
    /// A validated PT_LOAD. A zero file length still claims memory.
    struct Segment {
        /// Byte offset in the kernel file.
        let offset: Int

        /// Physical and virtual address, identical in this kernel.
        let address: UInt

        /// How many initialized bytes to copy.
        let fileBytes: Int

        /// First byte past the segment in memory.
        let end: UInt

        /// ELF PF_R, PF_W and PF_X bits.
        let flags: UInt32
    }

    /// ELF64 Ehdr and Phdr sizes, in bytes.
    private static let headerBytes = 64

    /// The program header stride, independent of the host ABI.
    private static let stride = 56

    /// Bound the pairwise overlap check on untrusted counts.
    private static let headerLimit = 32

    /// PT_LOAD, PT_NOTE, PT_TLS and the two GNU annotations emitted by lld.
    private static let load: UInt32 = 1

    /// A note carries the kernel's handoff version.
    private static let note: UInt32 = 4

    /// Only zero-initialized TLS is supported by kernel.ld.
    private static let tls: UInt32 = 7

    /// The stack must be non-executable.
    private static let stack: UInt32 = 0x6474e551

    /// Relocation read-only metadata requires no file copy.
    private static let relro: UInt32 = 0x6474e552

    /// Visits every load exactly once, in file order, only after the whole image passes.
    static func plan(_ file: RawSpan, for layout: BootLayout, visit: (Segment) -> Void) -> Bool {
        guard file.byteCount >= headerBytes,
            file.littleEndian(as: UInt32.self) == 0x464c457f,
            file.littleEndian(fromByteOffset: 4, as: UInt16.self) == 0x0102,
            file.littleEndian(fromByteOffset: 6, as: UInt8.self) == 1,
            file.littleEndian(fromByteOffset: 16, as: UInt16.self) == 2,
            file.littleEndian(fromByteOffset: 18, as: UInt16.self) == 183,
            file.littleEndian(fromByteOffset: 20, as: UInt32.self) == 1,
            word(file, 24) == layout.entry,
            file.littleEndian(fromByteOffset: 52, as: UInt16.self) == headerBytes,
            file.littleEndian(fromByteOffset: 54, as: UInt16.self) == stride
        else { return false }

        let count = Int(file.littleEndian(fromByteOffset: 56, as: UInt16.self))
        guard count > 0, count <= headerLimit, word(file, 32) >= headerBytes,
            let first = Int(exactly: word(file, 32)), first <= file.byteCount - count * stride
        else { return false }

        var hasEntry = false
        var hasContract = false
        for index in 0..<count {
            let at = first + index * stride
            let kind = file.littleEndian(fromByteOffset: at, as: UInt32.self)
            let flags = file.littleEndian(fromByteOffset: at + 4, as: UInt32.self)
            let offset = word(file, at + 8)
            let length = word(file, at + 32)
            guard offset <= file.byteCount, length <= UInt(file.byteCount) - offset else { return false }

            switch kind {
            case load:
                guard validLoad(file, at, layout) else { return false }
                let current = segment(file, at)
                for previous in 0..<index {
                    let other = first + previous * stride
                    if file.littleEndian(fromByteOffset: other, as: UInt32.self) == load,
                        conflicts(current, segment(file, other))
                    {
                        return false
                    }
                }

                if current.address == layout.entry && flags == 5 && length >= 4 { hasEntry = true }
            case note:
                guard !hasContract, length == 32, matches(file, Int(offset), layout) else { return false }
                hasContract = true
            case tls:
                guard length == 0 else { return false }
            case stack:
                guard flags & 1 == 0 else { return false }
            case 0, relro: break
            default: return false
            }
        }

        guard hasEntry, hasContract else { return false }
        for index in 0..<count {
            let at = first + index * stride
            if file.littleEndian(fromByteOffset: at, as: UInt32.self) == load {
                visit(segment(file, at))
            }
        }

        return true
    }

    private static func word(_ file: RawSpan, _ at: Int) -> UInt {
        file.littleEndian(fromByteOffset: at, as: UInt.self)
    }

    private static func validLoad(_ file: RawSpan, _ at: Int, _ layout: BootLayout) -> Bool {
        let address = word(file, at + 16)
        let size = word(file, at + 40)
        let alignment = word(file, at + 48)
        let flags = file.littleEndian(fromByteOffset: at + 4, as: UInt32.self)
        guard address == word(file, at + 24), address >= layout.entry, size > 0, size <= layout.slotBytes,
            address - layout.entry <= layout.slotBytes - size, word(file, at + 32) <= size,
            flags == 4 || flags == 5 || flags == 6
        else { return false }

        return alignment <= 1
            || (alignment.nonzeroBitCount == 1 && address % alignment == word(file, at + 8) % alignment)
    }

    private static func segment(_ file: RawSpan, _ at: Int) -> Segment {
        let address = word(file, at + 24)
        return Segment(
            offset: Int(word(file, at + 8)), address: address, fileBytes: Int(word(file, at + 32)),
            end: address + word(file, at + 40), flags: file.littleEndian(fromByteOffset: at + 4, as: UInt32.self))
    }

    private static func conflicts(_ a: Segment, _ b: Segment) -> Bool {
        if a.address < b.end && b.address < a.end { return true }

        let page = BootLayout.pageBytes
        return (a.flags | b.flags) & 3 == 3 && a.address / page <= (b.end - 1) / page
            && b.address / page <= (a.end - 1) / page
    }

    /// Exactly one someOS note. Its 7-byte name includes NUL, followed by one padding byte.
    private static func matches(_ file: RawSpan, _ at: Int, _ layout: BootLayout) -> Bool {
        func field(_ offset: Int) -> UInt32 {
            file.littleEndian(fromByteOffset: at + offset, as: UInt32.self)
        }

        return field(0) == 7 && field(4) == 12 && field(8) == 1 && word(file, at + 12) == 0x534f656d6f73
            && field(20) == 1 && field(24) == layout.headerOffset && field(28) == layout.slotBytes
    }
}
