import Store
import StoreFormat

/// The entries of the author's collection.
enum Keys {
    /// The document every boot writes the next edition of.
    static var welcome: Key<Document> { Key("welcome") }

    /// A document that never outlives the commit after the one that made it.
    static var draft: Key<Document> { Key("draft") }
}
