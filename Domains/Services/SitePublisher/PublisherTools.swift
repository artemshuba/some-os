import someOS

/// What every session of the publisher uses: its pages, its clock and the right to the site.
final class PublisherTools: Sendable {
    let allowance: PageAllowance
    let clock: MonotonicClock
    let desk: PublisherDesk

    init(allowance: consuming PageAllowance, clock: consuming MonotonicClock, desk: PublisherDesk) {
        self.allowance = allowance
        self.clock = clock
        self.desk = desk
    }

    /// The moment `nanoseconds` from now.
    func deadline(after nanoseconds: UInt64) -> ClockInstant {
        clock.now().advanced(byNanoseconds: nanoseconds)
    }
}
