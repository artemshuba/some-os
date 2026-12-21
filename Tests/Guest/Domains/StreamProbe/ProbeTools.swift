import someOS

/// What every stream of the probe uses: its pages, its clock and the way to say what it saw.
final class ProbeTools: Sendable {
    let allowance: PageAllowance
    let clock: MonotonicClock
    private let notes: Sender<ProbeNote>

    init(
        allowance: borrowing PageAllowance, clock: consuming MonotonicClock, notes: borrowing Sender<ProbeNote>
    ) throws(ProbeSetupError) {
        do throws(PageError) {
            self.allowance = try allowance.duplicate()
        } catch {
            throw .noPages
        }

        do throws(ChannelError) {
            self.notes = try notes.duplicate()
        } catch {
            throw .noNotes
        }

        self.clock = clock
    }

    /// The moment `nanoseconds` from now.
    func deadline(after nanoseconds: UInt64) -> ClockInstant {
        clock.now().advanced(byNanoseconds: nanoseconds)
    }

    /// Says what the probe saw. A note that finds nobody is lost: the boot thread is gone.
    func note(_ note: ProbeNote) async {
        try? await notes.send(note)
    }
}
