/// A running total that greeter's child tasks add to, each from its own task: an actor, so the
/// domain's jobs include an actor's, which the runtime makes outside the task that sends them.
actor Tally {
    /// The sum of what was added so far.
    private(set) var total = 0

    /// Adds `part` to the total.
    func add(_ part: Int) {
        total += part
    }
}
