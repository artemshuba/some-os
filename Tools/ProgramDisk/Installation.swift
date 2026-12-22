import ProgramLibrary
import ShellSession
import ShellSyntax
import StoreFormat
import Support

/// A program on its way to a disk: what the manifest will say of it, and its image.
struct Installation {
    /// What the manifest will say.
    private(set) var program: InstalledProgram

    /// The image's bytes; nil when there will be none, which only ``Defect/missingImage`` asks for.
    private(set) var image: [UInt8]?

    /// The executable `file` as the program `name`, which does what `description` says.
    ///
    /// Everything is checked that the system checks before it starts a program, so a disk never gets one that the
    /// system refuses. The system checks all of it again: a disk may come from anywhere.
    ///
    /// - Throws: ``ProgramDiskError``, for the first thing that is wrong.
    init(_ file: [UInt8], as name: String, description: String, readsInput: Bool) throws(ProgramDiskError) {
        try Self.checkCommand(name, description)
        try Self.checkImage(file)
        try self.init(unchecked: file, as: name, description: description, readsInput: readsInput)
    }

    /// This installation, of a program that was checked, with `defect` in it.
    func with(_ defect: Defect) throws(ProgramDiskError) -> Installation {
        var changed = self
        var bytes = image ?? []

        switch defect {
        case .missingImage:
            changed.image = nil

        case .shortImage:
            changed.image = bytes.dropLast()

        case .wrongDigest:
            bytes[bytes.count - 1] ^= 1
            changed.image = bytes

        case .damagedProgram:
            // The first byte of what every ELF file starts with.
            bytes[0] ^= 1
            changed = try relisted(as: bytes)

        case .oversizedImage:
            bytes += [UInt8](repeating: 0, count: Int(InstalledProgram.maximumImageByteCount) + 1 - bytes.count)
            changed = try relisted(as: bytes)
        }

        return changed
    }

    /// The same command with `file` as its image, which the manifest describes as it is.
    private func relisted(as file: [UInt8]) throws(ProgramDiskError) -> Installation {
        try Installation(
            unchecked: file, as: program.name.text, description: program.description, readsInput: program.readsInput)
    }

    /// The installation of `file` as it is, whatever is in it.
    private init(
        unchecked file: [UInt8],
        as name: String,
        description: String,
        readsInput: Bool
    ) throws(ProgramDiskError) {
        let program = StoreName(name).flatMap {
            InstalledProgram(
                name: $0, description: description, readsInput: readsInput, imageByteCount: UInt64(file.count),
                imageDigest: SHA256.digest(of: file.span))
        }

        guard let program else {
            throw .badName(name)
        }

        self.program = program
        image = file
    }

    /// Checks that a shell can show the command and start it by `name`.
    private static func checkCommand(_ name: String, _ description: String) throws(ProgramDiskError) {
        let bytes = Array(name.utf8)

        guard case .programs(let stages) = Command.parse(bytes), stages.count == 1, stages[0].all == [bytes] else {
            throw .badName(name)
        }

        guard ShellCatalogEntry(name: bytes, description: Array(description.utf8)) != nil else {
            throw .badDescription(description)
        }
    }

    /// Checks that a box of the kernel's can load `file`.
    private static func checkImage(_ file: [UInt8]) throws(ProgramDiskError) {
        guard file.count <= InstalledProgram.maximumImageByteCount else {
            throw .tooLarge(byteCount: file.count)
        }

        let program: ELFImage

        do {
            program = try ELFImage(reading: ByteArray(file), within: BoxLayout.programArea)
        } catch {
            throw .notAProgram(error)
        }

        guard TrialBox.canLoad(program) else {
            throw .tooLargeForABox
        }
    }
}
