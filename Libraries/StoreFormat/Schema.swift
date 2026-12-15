/// What an object's payload holds: the name of its type and the version of its encoding.
///
/// It lies in the object, inside what the digest covers, so equal payloads of two types are two
/// objects, and a reader that expects another type finds out.
public struct Schema: BitwiseCopyable, Hashable, Sendable {
    /// The type's name, which never changes while stores hold values of it.
    public let name: StoreName

    /// The encoding's version, which grows when the encoding changes.
    public let version: UInt32

    /// The schema of the type `name`, encoded as its version `version` says.
    public init(name: StoreName, version: UInt32) {
        self.name = name
        self.version = version
    }
}
