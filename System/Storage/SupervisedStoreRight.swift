import Store
import StoreFormat
import Support
import someOS

/// A right to one collection of the store for a domain that a supervisor starts again: each life of the storage
/// domain and each life of the holder may come while the other goes on.
///
/// The kernel keeps the right at the storage domain's current life, and gives every life of the holder a copy.
/// So that life serves its client until ``end()``, however often the holder starts again.
///
/// - Context: Thread, under the kernel lock.
final class SupervisedStoreRight: StoreRight {
    /// How many rights can wait for the holder: that of a life of the storage domain that just ended, and that
    /// of the next.
    private static let rightCapacity = 2

    private static let handOffFailedReason: StaticString = "the kernel could not hand over the right to a collection"

    /// The right at the current life of the storage domain; nil before the first, and after ``end()``.
    private var current: Sender<StoreRequest>?

    /// Where the holder's current life gets the rights; nil without one, and after ``end()``.
    private var taker: Sender<Sender<StoreRequest>>?

    /// Whether ``end()`` was called.
    private var hasEnded = false

    /// Where a new life of the holder gets the right at each life of the storage domain, at the current one at
    /// once, for the kernel to send it. Closed when no right will come.
    func takeRights() -> Receiver<Sender<StoreRequest>> {
        let rights = DomainServices.makeChannel(
            of: Sender<StoreRequest>.self, capacity: Self.rightCapacity, senderHeldBy: .kernel,
            receiverHeldBy: .kernel)

        guard !hasEnded else {
            return rights.second
        }

        switch current {
        case .some(let current):
            _ = rights.first.sendWithoutWaiting(DomainServices.duplicate(current, heldBy: .kernel))
        case .none:
            break
        }

        taker = .some(rights.first)
        return rights.second
    }

    /// A channel `holder` receives on, with ``takeRights()`` in it and closed behind it: what comes in a message is
    /// the holder's own, to keep where it likes.
    func hand(to holder: SlotHolder) -> Receiver<Receiver<Sender<StoreRequest>>> {
        let channel = DomainServices.makeChannel(
            of: Receiver<Sender<StoreRequest>>.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: holder)

        guard channel.first.sendWithoutWaiting(takeRights()) else {
            panic(Self.handOffFailedReason)
        }

        return channel.second
    }

    override func pass(_ right: consuming Sender<StoreRequest>) {
        guard !hasEnded else {
            return
        }

        _ = taker?.sendWithoutWaiting(DomainServices.duplicate(right, heldBy: .kernel))
        current = .some(right)
    }

    /// Lets the storage domain's client go once the holder has, and tells the holder that no other right comes.
    override func end() {
        hasEnded = true
        taker = nil
        current = nil
    }
}
