import someOS

/// What one task at a time holds, so that the others wait where an actor would let them in.
final class Baton: Sendable {
    /// Takes the mark of the task that holds the baton: the next task's waits, as the channel has room for one.
    private let mark: Sender<Bool>

    /// Where the mark lies meanwhile.
    private let place: Receiver<Bool>

    /// A baton that nobody holds.
    init() throws(ChannelError) {
        let channel = try makeChannel(of: Bool.self, capacity: 1)
        mark = channel.first
        place = channel.second
    }

    /// Waits until nobody holds the baton, and takes it. Returns false when the task was cancelled meanwhile.
    func take() async -> Bool {
        (try? await mark.send(true)) != nil
    }

    /// Lets the task that waited longest take the baton, if one does.
    func giveBack() {
        _ = place.receiveWithoutWaiting()
    }
}
