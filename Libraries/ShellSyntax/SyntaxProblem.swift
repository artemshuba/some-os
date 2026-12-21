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

    /// A bar has no command on one of its sides.
    case missingStage

    /// More commands joined than ``CommandLimits/stageCount``.
    case tooManyStages

    /// A command of the interpreter's own is joined with a bar. Only programs can be.
    case joinedBuiltIn(Command.BuiltIn)
}
