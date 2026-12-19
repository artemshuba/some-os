/// When a wait ends if nothing else ends it first.
package struct WaitDeadline: Sendable {
    /// The moment it ends at, on `clock`.
    package let moment: ClockInstant

    /// The slot of the clock that tells the time, the waiting domain's.
    package let clock: SlotName

    package init(moment: ClockInstant, clock: SlotName) {
        self.moment = moment
        self.clock = clock
    }
}
