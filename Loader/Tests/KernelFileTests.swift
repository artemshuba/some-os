import Testing

@testable import LoaderSupport

/// The host fixture is deliberately small. Its final two loads share one page.
struct KernelFileTests {
    /// Synthetic board, independent of the addresses used by QEMU.
    private let board = BootLayout(tree: 0x200000, entry: 0x400000, slotBytes: 0x200000, headerOffset: 0x1c0000)

    /// A valid ELF with an executable word, a data word, a gap and a zeroed tail.
    private var file: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 352)
        write(0x00010102464c457f, at: 0, in: &bytes)
        write(0x0000000100b70002, at: 16, in: &bytes)
        write(board.entry, at: 24, in: &bytes)
        write(64, at: 32, in: &bytes)
        write(0x000400380040, at: 52, in: &bytes)

        for (index, address) in [board.entry, board.entry + 4096, board.entry + 4112].enumerated() {
            let at = 64 + index * 56
            write(index == 0 ? 0x500000001 : 0x600000001, at: at, in: &bytes)
            write(320 + UInt(index) * 8, at: at + 8, in: &bytes)
            write(address, at: at + 16, in: &bytes)
            write(address, at: at + 24, in: &bytes)
            write(index == 2 ? 0 : 8, at: at + 32, in: &bytes)
            write(8, at: at + 40, in: &bytes)
            write(8, at: at + 48, in: &bytes)
        }

        write(4, at: 232, in: &bytes)
        write(288, at: 240, in: &bytes)
        write(32, at: 264, in: &bytes)
        write(0xc00000007, at: 288, in: &bytes)
        write(1, at: 296, in: &bytes)
        write(0x534f656d6f73, at: 300, in: &bytes)
        write(2, at: 308, in: &bytes)
        write(board.headerOffset | (board.slotBytes << 32), at: 312, in: &bytes)
        return bytes
    }

    private func write(_ value: UInt, at offset: Int, in bytes: inout [UInt8]) {
        for index in 0..<8 {
            bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8))
        }
    }

    private func rejectedWithoutWrites(_ bytes: [UInt8]) -> Bool {
        var visits = 0
        let accepted = KernelFile.plan(bytes.span.bytes, for: board) { _ in visits += 1 }
        return !accepted && visits == 0
    }

    @Test
    func adjacentDataAndZeroFillMayShareAPage() {
        var lengths: [Int] = []
        let accepted = KernelFile.plan(file.span.bytes, for: board) { lengths.append($0.fileBytes) }

        #expect(accepted)
        #expect(lengths == [8, 8, 0])
    }

    /// Move the program header table past the data and append the annotations in kernel.ld.
    @Test
    func zeroInitializedTLSRelroAndStackDescribeMemoryWithoutAddingLoads() {
        var bytes = file
        let first = bytes.count
        let stride = 56
        bytes.append(contentsOf: bytes[64..<288])
        let tls = bytes.count
        let relro = tls + stride
        let stack = relro + stride
        bytes.append(contentsOf: repeatElement(0, count: 3 * stride))
        write(UInt(first), at: 32, in: &bytes)
        write(7, at: 56, in: &bytes)

        // PT_TLS, PT_GNU_RELRO and PT_GNU_STACK, with the permissions of the direct kernel.
        write(0x400000007, at: tls, in: &bytes)
        write(336, at: tls + 8, in: &bytes)
        write(board.entry + 4104, at: tls + 16, in: &bytes)
        write(board.entry + 4104, at: tls + 24, in: &bytes)
        write(64, at: tls + 40, in: &bytes)
        write(8, at: tls + 48, in: &bytes)
        write(0x46474e552, at: relro, in: &bytes)
        write(328, at: relro + 8, in: &bytes)
        write(board.entry + 4096, at: relro + 16, in: &bytes)
        write(board.entry + 4096, at: relro + 24, in: &bytes)
        write(8, at: relro + 32, in: &bytes)
        write(8, at: relro + 40, in: &bytes)
        write(0x66474e551, at: stack, in: &bytes)

        var lengths: [Int] = []
        let accepted = KernelFile.plan(bytes.span.bytes, for: board) { lengths.append($0.fileBytes) }
        #expect(accepted)
        #expect(lengths == [8, 8, 0])

        write(1, at: tls + 32, in: &bytes)
        #expect(rejectedWithoutWrites(bytes))
        write(0, at: tls + 32, in: &bytes)
        write(0x76474e551, at: stack, in: &bytes)
        #expect(rejectedWithoutWrites(bytes))
    }

    @Test
    func everyTruncationBeforeTheLastFileByteIsRefused() {
        let bytes = file
        for end in 0..<336 {
            #expect(rejectedWithoutWrites(Array(bytes[..<end])), "accepted a file ending at byte \(end)")
        }
    }

    @Test
    func invalidHeadersAndLateErrorsPreventAllWrites() {
        let changes: [(Int, UInt)] = [
            (0, 0), (16, 3), (24, board.entry + 4), (32, .max), (52, .max),
            (64, 0x700000001), (72, .max), (80, board.entry + 8), (96, 9), (104, .max),
            (112, 3), (112, 4096), (176, 2), (176, 3), (176, 0x700000001), (216, .max),
            (232, 0), (240, .max), (264, 31), (288, 0), (308, 2), (312, .max),
        ]
        for (offset, value) in changes {
            var bytes = file
            write(value, at: offset, in: &bytes)

            #expect(rejectedWithoutWrites(bytes), "accepted field at \(offset) set to \(value)")
        }
    }

    @Test
    func overlappingBytesOrWritableCodePagesAreRefused() {
        for address in [board.entry, board.entry + 8, board.entry + 4096, board.entry + board.slotBytes] {
            var bytes = file
            write(address, at: 192, in: &bytes)
            write(address, at: 200, in: &bytes)

            #expect(rejectedWithoutWrites(bytes), "accepted destination \(address)")
        }
    }
}
