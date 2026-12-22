import StoreFormat

/// What a session asks of the programs domain. Each question is answered from the newest revision of the disk's
/// programs.
public enum ProgramQuery: BitwiseCopyable, Sendable {
    /// The program at this position in the order of their names, for a list.
    case entry(at: Int)

    /// The program of this name, without its image.
    case entryNamed(StoreName)

    /// The program of this name with its image, checked.
    case image(StoreName)
}
