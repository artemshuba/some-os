/// What a store's superblock names: its collections, each by its newest revision.
public struct StoreRoot: Equatable, StoredValue {
    /// The store's own name for its objects: no client stores one.
    public static var schema: Schema { Schema(name: "store.root", version: 1) }

    /// The store's collections.
    public let collections: Directory

    /// The root of a store that holds `collections`.
    public init(collections: Directory = Directory()) {
        self.collections = collections
    }

    public init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        guard version == Self.schema.version else {
            throw .unsupportedVersion
        }

        collections = try Directory(from: &decoder)
    }

    public func encode(into encoder: inout ObjectEncoder) {
        collections.encode(into: &encoder)
    }
}
