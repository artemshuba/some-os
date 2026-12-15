import Store
import StoreFormat

/// The entries of the churner's collections.
enum Keys {
    /// The page every commit of the churn replaces. It bears the number of the revision it is committed in.
    static var page: Key<Page> { Key("page") }

    /// The leaf `number`, one of those that fill the store.
    static func leaf(_ number: Int) throws(StoreError) -> Key<Leaf> {
        guard let name = StoreName("leaf \(number)") else {
            throw .refused
        }

        return Key(name)
    }
}
