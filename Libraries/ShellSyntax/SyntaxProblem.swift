/// Why a line is not a command. It is refused as a whole: no recognized prefix of it runs.
public enum SyntaxProblem: Error, Equatable, Sendable {
    /// A double quote has no partner on the line.
    case unmatchedQuote

    /// The line ends with a backslash, which escapes nothing.
    case danglingEscape

    /// A backslash stands before something other than a double quote or a backslash.
    case unsupportedEscape

    /// A byte that is not printable ASCII.
    case invalidByte

    /// The name is empty, or longer than ``CommandLimits/nameByteCount``.
    case invalidName

    /// More operands than ``CommandLimits/operandCount``.
    case tooManyOperands

    /// The words take more than ``CommandLimits/packedByteCount`` bytes with their terminators.
    case tooLong
}
