/// One revision of a collection: its entries, and the revision before it.
public struct StoreCollection: Equatable, StoredValue {
    /// The store's own name for its objects: no client stores one.
    public static var schema: Schema { Schema(name: "store.collection", version: 1) }

    /// The revision of a collection's first commit. Revision 0 is the empty collection before it.
    static let firstRevision: UInt64 = 1

    /// Which revision it is, from ``firstRevision`` up.
    public let revision: UInt64

    /// The object of the revision before it; nil for the first. The payload holds it, not the links,
    /// so that it keeps no object from being freed.
    public let previous: Digest?

    /// The collection's entries.
    public let entries: Directory

    /// Revision `revision` with `entries`, after the one `previous` holds.
    public init(revision: UInt64, previous: Digest?, entries: Directory) {
        self.revision = revision
        self.previous = previous
        self.entries = entries
    }

    public init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        guard version == Self.schema.version else {
            throw .unsupportedVersion
        }

        revision = try decoder.readInteger()

        // The next revision is one more.
        guard revision >= Self.firstRevision, revision < .max else {
            throw .damaged
        }

        previous = try decoder.readBool() ? try decoder.readDigest() : nil
        entries = try Directory(from: &decoder)
    }

    public func encode(into encoder: inout ObjectEncoder) {
        encoder.write(revision)
        encoder.write(previous != nil)

        if let previous {
            encoder.write(previous)
        }

        entries.encode(into: &encoder)
    }
}
