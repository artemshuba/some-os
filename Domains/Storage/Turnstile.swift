import SwiftOS

/// Where tasks of one actor wait until another of its tasks changes what they wait for.
///
/// Each waits on a channel of its own that nobody sends on. Waking drops the channels' senders, and a
/// task whose channel closed looks again.
struct Turnstile {
    /// The sender a waiting task waits to be dropped. A class, for an array to hold it.
    private final class Barrier: Sendable {
        /// The sender, never used.
        private let sender: Sender<Bool>

        /// The barrier of `sender`.
        init(_ sender: consuming Sender<Bool>) {
            self.sender = sender
        }
    }

    /// What the waiting tasks wait for, first to wait first.
    private var barriers: [Barrier] = []

    /// A new barrier: the channel it returns closes at the next ``wakeAll()``.
    mutating func join() throws(ChannelError) -> Receiver<Bool> {
        let channel = try makeChannel(of: Bool.self, capacity: 1)
        barriers.append(Barrier(channel.first))
        return channel.second
    }

    /// Wakes every waiting task. Each looks again, and waits again if another was faster.
    mutating func wakeAll() {
        barriers.removeAll()
    }

    /// Waits until `barrier`, from ``join()``, closes; returns false when the task was cancelled
    /// meanwhile.
    static func wait(for barrier: consuming Receiver<Bool>) async -> Bool {
        do throws(ChannelError) {
            _ = try await barrier.receive()
            return true
        } catch {
            return error == .closed
        }
    }
}
