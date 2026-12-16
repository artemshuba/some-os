import StoreFormat

/// The name of an entry that holds bytes, as many as there is room for, in whichever revision it is read.
///
/// They are read and written a run at a time, so neither the client nor the storage domain ever holds all of
/// them. An entry holds bytes or a typed value: asked for by the other's ``Key``, it is
/// ``StoreError/wrongSchema``.
public struct LargeKey: Hashable, Sendable {
    /// The most bytes one call reads or writes. A write of as many from a multiple of it on is the cheapest: it
    /// reads nothing that was there.
    public static var maximumTransferByteCount: Int { LargeValue.maximumTransferByteCount }

    /// The entry's name.
    public let name: StoreName

    /// The key of the entry `name`.
    public init(_ name: StoreName) {
        self.name = name
    }
}
