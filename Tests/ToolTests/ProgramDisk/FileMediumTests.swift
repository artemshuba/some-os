import Foundation
import StoreFormat
import Testing

@testable import ProgramDisk

/// An image file as what a store lies on.
struct FileMediumTests {
    private static let blockCount = 256

    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    @Test func blocksAreWhatWasWritten() async throws {
        let path = folder.path("disk.img")

        do {
            let medium = try makeImage(path)
            let bytes = [UInt8](repeating: 7, count: 2 * StoreGeometry.blockByteCount)
            _ = try await medium.write(FileBuffer(holding: bytes[...]), at: 9)
            try await medium.flush()
        }

        let medium = try FileMedium(openingImageAt: path)
        let found = try await medium.read(8, into: FileBuffer(blockCount: 4)).bytes
        let empty = [UInt8](repeating: 0, count: StoreGeometry.blockByteCount)

        #expect(medium.blockCount == Self.blockCount)
        #expect(found == empty + [UInt8](repeating: 7, count: 2 * StoreGeometry.blockByteCount) + empty)
    }

    @Test(arguments: [-1, Self.blockCount - 1, Self.blockCount, Int.max])
    func blocksOutsideTheImageAreRefused(block: Int) async throws {
        let path = folder.path("disk.img")
        let medium = try makeImage(path)

        await #expect(throws: StoreFailure.medium) { _ = try await medium.read(block, into: FileBuffer(blockCount: 2)) }
        await #expect(throws: StoreFailure.medium) { _ = try await medium.write(FileBuffer(blockCount: 2), at: block) }

        let size = try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int
        #expect(size == Self.blockCount * StoreGeometry.blockByteCount)
    }

    @Test func anImageCutShortWhileItIsOpenIsNotReadPastItsEnd() async throws {
        let path = folder.path("disk.img")
        let medium = try makeImage(path)
        try #require(truncate(path, off_t(StoreGeometry.blockByteCount)) == 0)

        await #expect(throws: StoreFailure.medium) { _ = try await medium.read(0, into: FileBuffer(blockCount: 2)) }
    }

    @Test func anImageIsOpenOnceAtATime() throws {
        let path = folder.path("disk.img")

        do {
            let medium = try makeImage(path)
            #expect(throws: ProgramDiskError.inUse(path)) { _ = try FileMedium(openingImageAt: path) }
            #expect(medium.blockCount == Self.blockCount)
        }

        _ = try FileMedium(openingImageAt: path)
    }

    @Test func aFileThatIsThereIsNotMadeAgain() throws {
        let path = folder.path("notes.txt")
        try Data("mine".utf8).write(to: URL(filePath: path))

        #expect(throws: ProgramDiskError.self) { _ = try makeImage(path) }
        #expect(try Data(contentsOf: URL(filePath: path)) == Data("mine".utf8))
    }

    @Test func whatIsNoFileIsRefused() {
        #expect(throws: ProgramDiskError.self) { _ = try FileMedium(openingImageAt: folder.path("absent.img")) }
        #expect(throws: ProgramDiskError.self) { _ = try FileMedium(openingImageAt: "/dev/null") }
    }

    /// A new image of ``blockCount`` blocks at `path`.
    private func makeImage(_ path: String) throws(ProgramDiskError) -> FileMedium {
        try FileMedium(makingImageAt: path, byteCount: Self.blockCount * StoreGeometry.blockByteCount)
    }
}
