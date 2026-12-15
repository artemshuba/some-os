/// One entry of a ``Directory``: a name and the object it stands for.
public struct DirectoryEntry: BitwiseCopyable, Equatable, Sendable {
    /// The entry's name.
    public let name: StoreName

    /// The object's digest.
    public let digest: Digest

    /// The entry `name`, which stands for the object of `digest`.
    public init(name: StoreName, digest: Digest) {
        self.name = name
        self.digest = digest
    }
}
