/// What the kernel answers when a domain takes the interrupt it waits for.
package enum InterruptTake: Sendable {
    /// The line has interrupted since it was armed: the interrupt is taken.
    case fired

    /// It has not yet: the task waits.
    case waiting

    /// The caller does not hold the line.
    case closed
}
