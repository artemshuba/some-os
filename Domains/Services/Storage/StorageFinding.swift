import someOS

/// What a life of the storage domain found on the blocks it was given, for the kernel that started it. Its
/// console line says the same in words, with the reason.
public enum StorageFinding: BitwiseCopyable, Equatable, Transferable {
    /// A store of `mebibytes`, whole ones, which the life serves.
    case store(mebibytes: Int)

    /// No store, and nothing a store was ever made on.
    case nothing

    /// Something the life left alone: a store it cannot open, or a disk that may hold none.
    case unusable
}
