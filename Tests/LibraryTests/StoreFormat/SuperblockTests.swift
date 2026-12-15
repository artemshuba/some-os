import Testing

@testable import StoreFormat

struct SuperblockTests {
    /// A superblock of the second block.
    private static var superblock: Superblock {
        Superblock(generation: 3, blockCount: 768, tail: 9, root: SHA256.digest(of: [1].span))
    }

    /// The block that holds `superblock`.
    private static func bytes(of superblock: Superblock) -> [UInt8] {
        var bytes = [UInt8](repeating: 0xff, count: StoreGeometry.blockByteCount)
        var span = bytes.mutableSpan
        superblock.store(into: &span)
        return bytes
    }

    @Test func aSuperblockReadsBackFromItsOwnBlockAlone() {
        let bytes = Self.bytes(of: Self.superblock)

        #expect(Self.superblock.block == 1)
        #expect(Superblock.reading(bytes.span, ofBlock: 1) == .whole(Self.superblock))
        #expect(Superblock.reading(bytes.span, ofBlock: 0) == .broken)
    }

    /// The format's offsets, which are never to change.
    @Test func aSuperblocksBytesLieWhereTheFormatSays() {
        let bytes = Self.bytes(of: Self.superblock)

        #expect(Array(bytes[0..<8]) == Array("SWOSSTO1".utf8))
        #expect(Array(bytes[8..<16]) == [1, 0, 0, 0, 0, 0, 0, 0], "the format's version")
        #expect(Array(bytes[16..<24]) == [3, 0, 0, 0, 0, 0, 0, 0], "the generation")
        #expect(Array(bytes[24..<32]) == [0, 3, 0, 0, 9, 0, 0, 0], "the store's size and its tail")
        #expect(Digest(in: bytes.span, at: 32) == Self.superblock.root, "the root")
        #expect(Digest(in: bytes.span, at: 64) == SHA256.digest(of: bytes.span.extracting(0..<64)), "the checksum")
        #expect(bytes[96...].allSatisfy { $0 == 0 }, "the rest of the block")
    }

    @Test func everyChangedByteBreaksIt() {
        let bytes = Self.bytes(of: Self.superblock)

        for index in 0..<Superblock.byteCount {
            var changed = bytes
            changed[index] ^= 0x10
            #expect(Superblock.reading(changed.span, ofBlock: 1) == .broken, "byte \(index)")
        }
    }

    @Test func zerosAreBlankAndAnotherVersionIsUnsupported() {
        let blank = [UInt8](repeating: 0, count: StoreGeometry.blockByteCount)
        #expect(Superblock.reading(blank.span, ofBlock: 0) == .blank)

        var later = Self.bytes(of: Self.superblock)
        later[8] = 2
        var span = later.mutableSpan
        SHA256.digest(of: span.span.extracting(0..<64)).store(into: &span, at: 64)
        #expect(Superblock.reading(later.span, ofBlock: 1) == .unsupported)
    }

    /// Numbers no store has, with a checksum that fits them.
    @Test(arguments: [
        Superblock(generation: .max, blockCount: 768, tail: 9, root: SHA256.digest(of: [1].span)),
        Superblock(generation: 3, blockCount: 2, tail: 2, root: SHA256.digest(of: [1].span)),
        Superblock(generation: 3, blockCount: 1025, tail: 9, root: SHA256.digest(of: [1].span)),
        Superblock(generation: 3, blockCount: 768, tail: 2, root: SHA256.digest(of: [1].span)),
        Superblock(generation: 3, blockCount: 768, tail: 769, root: SHA256.digest(of: [1].span)),
    ])
    func impossibleNumbersAreBroken(superblock: Superblock) {
        #expect(Superblock.reading(Self.bytes(of: superblock).span, ofBlock: 1) == .broken)
    }
}
