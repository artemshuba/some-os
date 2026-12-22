import StoreFormat

/// An installed program as a session needs it: what `help` shows and what a launch asks, in a value of fixed size
/// that travels inside a message.
///
/// The disk's words are not trusted here: whatever could not be shown on a console is replaced.
public struct ProgramEntry: BitwiseCopyable, Sendable {
    /// The longest description an entry keeps, in bytes: as long as a shell's catalog shows.
    public static let descriptionByteCount = 48

    /// The description of a program that has none.
    private static let missingDescription = "No description"

    /// Stands for a byte of a text that a console would not print: a question mark.
    private static let replacement: UInt8 = 0x3F

    /// The bytes a console prints as they are.
    private static var printable: ClosedRange<UInt8> { UInt8(ascii: " ")...UInt8(ascii: "~") }

    /// The name it is started by.
    public let name: StoreName

    /// Whether it reads its input.
    public let readsInput: Bool

    /// The description, and zeroes after it.
    ///
    /// The size is ``descriptionByteCount``, which a generic argument cannot name.
    private var bytes = InlineArray<48, UInt8>(repeating: 0)

    /// How many of ``bytes`` the description takes.
    private var byteCount: UInt8 = 0

    /// The name as a console can show it: printable ASCII.
    public var printableName: [UInt8] {
        name.text.utf8.map { Self.printable.contains($0) ? $0 : Self.replacement }
    }

    /// What it does, in a few words of printable ASCII, never none.
    public var description: [UInt8] {
        (0..<Int(byteCount)).map { bytes[$0] }
    }

    /// The entry of `program`: its description is cut to ``descriptionByteCount`` bytes.
    public init(_ program: InstalledProgram) {
        name = program.name
        readsInput = program.readsInput

        let description = program.description.isEmpty ? Self.missingDescription : program.description

        for (index, byte) in description.utf8.prefix(Self.descriptionByteCount).enumerated() {
            bytes[index] = Self.printable.contains(byte) ? byte : Self.replacement
            byteCount += 1
        }
    }
}
