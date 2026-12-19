/// Why ``StandardInput/readLine(strippingNewline:)`` has no line, when the input has not ended.
public enum InputError: Error {
    /// The program was started without an input.
    case unavailable

    /// The next line was too long, or held a character the console does not take, and was thrown away.
    /// The call after this one reads on.
    case lineDiscarded

    /// The kernel refused the read for another reason.
    case refused
}
