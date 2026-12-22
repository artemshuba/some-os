import Darwin
import ProgramLibrary
import StoreFormat
import Support

/// Why the tool did not do what it was asked. The programs on the disk are the ones there were, unless the medium
/// failed while a commit was being published.
enum ProgramDiskError: Error, Equatable {
    /// The arguments make no sense.
    case usage(String)

    /// The system refused the file.
    case file(String, reason: String)

    /// Another process has the image open.
    case inUse(String)

    /// No image has that size.
    case badSize(String)

    /// No shell could start a program of that name, or its image's entry would have too long a name.
    case badName(String)

    /// A shell cannot show the description.
    case badDescription(String)

    /// The file is no program a box can run.
    case notAProgram(ELFError)

    /// The file has more bytes than an image may have.
    case tooLarge(byteCount: Int)

    /// The program's segments, its stack and its tables take more page frames than a box has.
    case tooLargeForABox

    /// The manifest has no room for another program.
    case tooManyPrograms

    /// The disk's manifest is not one this tool reads.
    case badManifest(ObjectError)

    /// The store in the image did not open, or did not take the program.
    case store(StoreFailure)

    /// The error that the last call to the system left for the file at `path`.
    static func lastFailure(at path: String) -> ProgramDiskError {
        .file(path, reason: unsafe String(cString: strerror(errno)))
    }
}

extension ProgramDiskError: CustomStringConvertible {
    var description: String {
        switch self {
        case .usage(let problem): "\(problem)\n\(DiskCommand.usage)"
        case .file(let path, let reason): "\(path): \(reason)"
        case .inUse(let path): "\(path) is in use by another process"
        case .badSize(let text):
            "\(text) is no size: say a number of bytes, whole blocks of 4K, or one like 4M, 1G or 1T"
        case .badName(let name):
            "'\(name)' cannot be a program's name: it is one word of up to 25 printable characters, and none of the "
                + "shell's own commands"
        case .badDescription(let text):
            "'\(text)' cannot be a description: it has from 1 to 48 printable characters"
        case .notAProgram(let error): "no program a box can run: \(error.reason)"
        case .tooLarge(let byteCount):
            "the program has \(byteCount) bytes, and an image at most \(InstalledProgram.maximumImageByteCount)"
        case .tooLargeForABox: "the program needs more page frames than a box has"
        case .tooManyPrograms: "the disk's list of programs is full"
        case .badManifest(let error): "the disk's list of programs is unreadable: \(error)"
        case .store(let failure): Self.sentence(for: failure)
        }
    }

    /// What `failure` means to somebody with an image file.
    private static func sentence(for failure: StoreFailure) -> String {
        switch failure {
        case .notProvisioned: "the image holds no store"
        case .tooSmall: "the image is smaller than any store: it takes at least 1M"
        case .full: "the disk is full"
        case .medium, .ended: "the image could not be read or written"
        default: "the store in the image cannot be used: \(failure)"
        }
    }
}
