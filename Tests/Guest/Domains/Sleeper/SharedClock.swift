import someOS

/// A clock that tasks of sleeper share, to wait on it beside the first task.
final class SharedClock: Sendable {
    private let clock: MonotonicClock

    init(_ clock: consuming MonotonicClock) {
        self.clock = clock
    }

    /// Sleeps until `deadline`; returns why the sleep ended before it, or nil when it did not.
    func sleep(until deadline: ClockInstant) async -> ClockError? {
        do throws(ClockError) {
            try await clock.sleep(until: deadline)
            return nil
        } catch {
            return error
        }
    }

    /// Waits until `deadline` for a message that never comes; returns why the wait failed, or nil when
    /// the deadline ended it.
    func waitForNothing(until deadline: ClockInstant) async -> ChannelError? {
        do throws(ChannelError) {
            let channel = try makeChannel(of: Int.self, capacity: 1)
            let sender = channel.first
            let receiver = channel.second
            _ = try await receiver.receive(until: deadline, on: clock)
            _ = consume sender
            return nil
        } catch {
            return error
        }
    }
}
