import ShellSyntax

/// One command of the session's catalog as `help` shows it: its name and what it does, in a value of
/// fixed size. It says nothing of whether this session may launch the command.
public struct ShellCatalogEntry: BitwiseCopyable, Sendable {
    /// Where the command's program comes from.
    public enum Origin: BitwiseCopyable, Sendable {
        /// The system carries it.
        case shipped

        /// It is installed on the data disk.
        case installed

        /// It is installed under the name of a command the system carries, which is the one that runs.
        case hidden
    }

    /// The longest description, in bytes.
    public static let descriptionByteCount = 48

    public let origin: Origin

    /// The name and the description right after it, and zeroes after both.
    ///
    /// The size is the two limits together, which a generic argument cannot name.
    private var bytes = InlineArray<80, UInt8>(repeating: 0)

    /// Where the name ends in ``bytes``.
    private var nameEnd: UInt8 = 0

    /// Where the description ends in ``bytes``.
    private var descriptionEnd: UInt8 = 0

    public var name: [UInt8] {
        (0..<Int(nameEnd)).map { bytes[$0] }
    }

    public var description: [UInt8] {
        (Int(nameEnd)..<Int(descriptionEnd)).map { bytes[$0] }
    }

    /// Nil when the name or the description is empty, too long or not printable ASCII.
    public init?(name: [UInt8], description: [UInt8], origin: Origin = .shipped) {
        guard (1...CommandLimits.nameByteCount).contains(name.count),
            (1...Self.descriptionByteCount).contains(description.count)
        else {
            return nil
        }

        self.origin = origin

        for (index, byte) in (name + description).enumerated() {
            guard CommandLimits.isPrintable(byte) else {
                return nil
            }

            bytes[index] = byte
        }

        nameEnd = UInt8(name.count)
        descriptionEnd = UInt8(name.count + description.count)
    }
}
