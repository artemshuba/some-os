/// Why the programs domain does not give what it was asked for. It then holds nothing for the question.
public enum ProgramRefusal: BitwiseCopyable, Equatable, Sendable {
    /// The disk lists no such program.
    case noSuchProgram

    /// The image is absent, has another size than the list says, or other bytes than its digest is of.
    case incomplete

    /// The image is larger than any box could load. None of it was read.
    case tooLarge

    /// There were no pages for the image. There may be some later.
    case noMemory

    /// The store cannot be read: its domain is gone, the disk fails, or the list is damaged.
    case noStore
}
