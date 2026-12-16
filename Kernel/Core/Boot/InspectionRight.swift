import Store
import Support
import SwiftOS

/// The right to have the whole store read and checked, as the kernel gives it: to one domain, again at each life of
/// the storage domain, as a ``StoreRight``.
///
/// A class, as that is.
///
/// - Context: Thread, as kernel code.
final class InspectionRight {
    /// How many requests the right's channel holds.
    private static let requestCapacity = 1

    private static let takenTwiceReason: StaticString = "the rights to inspect the store were granted twice"

    /// Where the holder gets the right at each life, until the supervisor lets the storage domain go.
    private var holder: Sender<Sender<InspectionRequest>>?

    /// The holder's end of that channel, until it is granted.
    private var granted: Receiver<Sender<InspectionRequest>>?

    /// The right of `holder`.
    init(heldBy holder: SlotHolder) {
        let rights = DomainServices.makeChannel(
            of: Sender<InspectionRequest>.self, capacity: StorageLives.expectedCount, senderHeldBy: .kernel,
            receiverHeldBy: holder)

        let sender = rights.first
        let receiver = rights.second
        self.holder = consume sender
        granted = consume receiver
    }

    /// The holder's end, for its grant, once.
    func takeGranted() -> Receiver<Sender<InspectionRequest>> {
        guard let receiver = granted.take() else {
            panic(Self.takenTwiceReason)
        }

        return receiver
    }

    /// Gives the holder the right at a new life of the storage domain, and returns what that life is to serve, the
    /// kernel's to hand over.
    func give() -> Receiver<InspectionRequest> {
        let requests = DomainServices.makeChannel(
            of: InspectionRequest.self, capacity: Self.requestCapacity, senderHeldBy: .kernel,
            receiverHeldBy: .kernel)

        // A right the holder never takes closes with the channel, and the life finds its inspector gone.
        _ = holder?.sendWithoutWaiting(requests.first)
        return requests.second
    }

    /// Closes the channel of rights: a holder that waits for another life finds that none will come.
    func end() {
        holder = nil
    }
}
