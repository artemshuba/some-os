import Store
import someOS

/// The right to the programs' collection at one life of the storage domain.
///
/// A class: the question under way keeps it while another replaces it.
final class StoreLife: Sendable {
    /// Which of the lives that this domain heard of it is, from 1 on.
    let number: Int

    /// The collection.
    let store: Store

    /// The right `right`, the `number`th that came.
    init(_ right: consuming Sender<StoreRequest>, number: Int) {
        self.number = number
        store = Store(right)
    }
}
