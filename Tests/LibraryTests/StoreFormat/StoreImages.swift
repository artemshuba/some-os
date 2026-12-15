import Foundation
import StoreFormat
import Testing

/// The disk images the tests write when they are asked to, and where.
enum StoreImages {
    /// The environment's variable that says where to write the images.
    private static let variable = "SWIFTOS_STORE_IMAGES"

    /// Where to write them; nil when nobody asked for them.
    static var directory: URL? {
        ProcessInfo.processInfo.environment[variable].map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    /// Writes what `disk` holds, sparse, as `name`.img, and what `chronicle` says of it as `name`.txt, its
    /// first line where the store lies.
    static func write(_ disk: SimulatedDisk, as name: String, _ chronicle: StoreChronicle) throws {
        let directory = try #require(Self.directory)
        let image = directory.appending(path: "\(name).img")
        try Data().write(to: image)
        let file = try FileHandle(forWritingTo: image)
        let blocks = disk.blocks

        for (block, bytes) in blocks.written {
            let offset = (SimulatedDisk.firstBlock + block) * StoreGeometry.blockByteCount
            try file.seek(toOffset: UInt64(offset))
            try file.write(contentsOf: bytes)
        }

        let size = (SimulatedDisk.firstBlock + blocks.count) * StoreGeometry.blockByteCount
        try file.truncate(atOffset: UInt64(size))
        try file.close()

        let lines = ["\(SimulatedDisk.firstBlock) \(blocks.count)"] + chronicle.lines()
        let text = lines.joined(separator: "\n") + "\n"
        try text.write(to: directory.appending(path: "\(name).txt"), atomically: true, encoding: .utf8)
    }
}
