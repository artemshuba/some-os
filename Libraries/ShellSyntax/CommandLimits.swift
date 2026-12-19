/// The bounds of one command line and of the launch it asks for. Both ends of a shell session check
/// them, so neither has to trust the other's arithmetic.
public enum CommandLimits {
    /// The longest line, in bytes, without its terminator.
    public static let lineByteCount = 80

    /// The longest command name, in bytes.
    public static let nameByteCount = 32

    /// How many operands may follow the name.
    public static let operandCount = 8

    /// The bytes of every word of a launch together, with the NUL that ends each.
    public static let packedByteCount = 96

    /// Whether a line or a word may hold `byte`: printable ASCII, from space to tilde.
    public static func isPrintable(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: " ") && byte <= UInt8(ascii: "~")
    }
}
