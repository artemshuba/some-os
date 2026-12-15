import Store
import StoreFormat

/// The entries of the author's collection that the reader reads.
enum Keys {
    /// The document every boot writes the next edition of.
    static var welcome: Key<Document> { Key("welcome") }

    /// A document that the revision after the one the author sends no longer has.
    static var draft: Key<Document> { Key("draft") }
}
