/// The general registers that mean something between a box and the kernel: what a box starts with, and what a
/// call leaves in them.
enum BoxRegister {
    /// Holds a call's number: x8.
    static let callNumber = 8

    /// Holds a call's result: x0.
    static let result = 0

    /// Holds the word the box starts with: x0, as the first argument of a call.
    static let argument = 0

    /// Holds how many words a box with ``BoxArguments`` starts with: x1.
    static let wordCount = 1

    /// Holds the address of the list of those words: x2.
    static let wordList = 2
}
