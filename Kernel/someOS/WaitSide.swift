/// What a task waits on: one side of a channel, a device's interrupt line, or a clock.
package enum WaitSide: Sendable {
    /// For room to send.
    case send

    /// For a message.
    case receive

    /// For the line's next interrupt.
    case interrupt

    /// Completion of one request on a shared device line.
    case completion(UInt64)

    /// For this moment on a clock.
    case deadline(ClockInstant)
}
