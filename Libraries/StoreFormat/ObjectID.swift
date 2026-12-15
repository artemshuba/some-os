/// The name of one immutable version of a `Value` in a store.
///
/// The type is what the program expects: whoever reads the object checks the schema it was stored
/// with. A changed value is another object with another name; what stays the same across versions is
/// the name of its entry in a collection.
public struct ObjectID<Value: StoredValue>: Hashable, Sendable {
    /// The object's digest.
    public let digest: Digest

    /// The name of the object of `digest`, expected to hold a `Value`.
    public init(_ digest: Digest) {
        self.digest = digest
    }

    /// The name of the object that holds `value`, in any store that has it. Anyone who knows a value can
    /// work out its name, which gives no access to it.
    ///
    /// - Throws: ``ObjectError/tooLarge`` or ``ObjectError/tooManyLinks`` when no object holds `value`.
    public init(of value: Value) throws(ObjectError) {
        digest = try ObjectContents(encoding: value).digest
    }
}
