import Foundation
import ProgramLibrary

/// What the tool was asked to do.
enum DiskCommand: Equatable {
    /// Make an image of `byteCount` bytes with an empty store.
    case make(image: String, byteCount: Int)

    /// Put the executable in the file `file` into the image, as the command that `options` say more of.
    case install(image: String, name: String, file: String, options: InstallOptions)

    /// Print what is in the image.
    case list(image: String)

    /// How the tool is called. `--defect` is for tests alone.
    static var usage: String {
        """
        usage: ProgramDisk make <image> [<size>]
               ProgramDisk install <image> <name> <executable> --description <text> [--reads-input] [--defect <defect>]
               ProgramDisk list <image>
        """
    }

    /// The size of an image whose size nobody says, 1 GiB, as `Tools/disk-image.py` has it. The file is sparse.
    private static let defaultByteCount = 1 << 30

    /// The command that `arguments` say, the tool's own name not among them.
    init(_ arguments: [String]) throws(ProgramDiskError) {
        switch (arguments.first, arguments.count) {
        case ("make", 2):
            self = .make(image: arguments[1], byteCount: Self.defaultByteCount)

        case ("make", 3):
            self = .make(image: arguments[1], byteCount: try ImageSize.byteCount(in: arguments[2]))

        case ("install", 4...):
            self = .install(
                image: arguments[1], name: arguments[2], file: arguments[3],
                options: try InstallOptions(arguments.dropFirst(4)))

        case ("list", 2):
            self = .list(image: arguments[1])

        default:
            throw .usage("no such command")
        }
    }

    /// Does it, and returns what to print.
    func run() async throws(ProgramDiskError) -> String {
        switch self {
        case .make(let image, let byteCount):
            _ = try await ProgramDisk(makingImageAt: image, byteCount: byteCount)
            return "\(image): an empty store of \(byteCount) bytes"

        case .install(let image, let name, let file, let options):
            var installation = try Installation(
                try Self.contents(of: file), as: name, description: options.description,
                readsInput: options.readsInput)

            if let defect = options.defect {
                installation = try installation.with(defect)
            }

            var disk = try await ProgramDisk(openingImageAt: image)
            try await disk.install(installation)
            return "\(image): installed \(Self.line(for: installation.program))"

        case .list(let image):
            let programs = try await ProgramDisk(openingImageAt: image).manifest().programs
            return programs.isEmpty ? "\(image): no programs" : programs.map(Self.line).joined(separator: "\n")
        }
    }

    /// One program, as a line of the tool's output.
    private static func line(for program: InstalledProgram) -> String {
        let input = program.readsInput ? ", reads its input" : ""
        return "\(program.name.text): \(program.description) (\(program.imageByteCount) bytes\(input), "
            + "SHA-256 \(program.imageDigest.hexadecimal))"
    }

    /// The bytes of the file at `path`, if it is small enough for an image.
    private static func contents(of path: String) throws(ProgramDiskError) -> [UInt8] {
        let data: Data

        do {
            // Mapped, so that a file that is far too large is refused before its bytes are read.
            data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        } catch {
            throw .file(path, reason: error.localizedDescription)
        }

        guard data.count <= InstalledProgram.maximumImageByteCount else {
            throw .tooLarge(byteCount: data.count)
        }

        return [UInt8](data)
    }
}
