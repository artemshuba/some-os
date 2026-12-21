/// A command's name and operands, within ``CommandLimits``. Making one checks them, so whoever holds
/// one need not.
public struct CommandWords: Equatable, Sendable {
    /// The exact, case-sensitive name of the command.
    public let name: [UInt8]

    /// What follows the name, in order. An empty operand is a word like any other.
    public let operands: [[UInt8]]

    /// Every word in order, the name first.
    public var all: [[UInt8]] { [name] + operands }

    /// How many bytes the words take packed, each followed by the NUL that ends it.
    public var packedByteCount: Int { all.reduce(0) { $0 + $1.count + 1 } }

    /// The words of a command line, the name first.
    ///
    /// - Throws: The first limit they break. No words at all break the name's.
    public init(_ words: [[UInt8]]) throws(SyntaxProblem) {
        guard let name = words.first, (1...CommandLimits.nameByteCount).contains(name.count) else {
            throw .invalidName
        }

        guard words.count - 1 <= CommandLimits.operandCount else {
            throw .tooManyOperands
        }

        for word in words {
            for byte in word where !CommandLimits.isPrintable(byte) {
                throw .invalidByte
            }
        }

        self.name = name
        operands = Array(words.dropFirst())

        guard packedByteCount <= CommandLimits.packedByteCount else {
            throw .tooLong
        }
    }
}
