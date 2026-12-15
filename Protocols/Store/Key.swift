import StoreFormat

/// The name of an entry that holds a `Value`, in whichever revision it is read.
///
/// A key stays the same while the value changes; one version of the value is an ``ObjectID``. The type
/// is what the program expects: whoever reads the entry checks the schema it was stored with.
public struct Key<Value: StoredValue>: Hashable, Sendable {
    /// The entry's name.
    public let name: StoreName

    /// The key of the entry `name`.
    public init(_ name: StoreName) {
        self.name = name
    }
}
