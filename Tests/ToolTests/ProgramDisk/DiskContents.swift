import ProgramLibrary
import StoreFormat

@testable import ProgramDisk

/// What a store in an image has, read past the tool's own `ProgramDisk`.
struct DiskContents {
    /// The programs its manifest lists.
    let programs: [InstalledProgram]

    /// The image of each that has one, by the program's name.
    let images: [String: [UInt8]]

    init(ofImageAt path: String) async throws {
        programs = try await ProgramDisk(openingImageAt: path).manifest().programs
        let engine = try await StoreEngine.open(try FileMedium(openingImageAt: path))
        let entries = try await engine.head(of: ProgramManifest.collection)?.entries
        var images: [String: [UInt8]] = [:]

        for program in programs {
            guard let link = try await engine.value(of: program.imageName, in: entries) else {
                continue
            }

            let value = try await engine.largeValue(of: link)
            var bytes: [UInt8] = []

            while bytes.count < Int(value.byteCount) {
                let count = value.readableByteCount(LargeValue.maximumTransferByteCount, at: UInt64(bytes.count))
                let buffer = try await engine.read(
                    value, at: UInt64(bytes.count), count: count,
                    into: FileBuffer(blockCount: StoreGeometry.blockCount(for: count)))
                bytes += buffer.bytes.prefix(count)
            }

            images[program.name.text] = bytes
        }

        self.images = images
    }
}
