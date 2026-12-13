/// Which side of a channel a task waits on.
package enum WaitSide: Sendable {
    /// For room to send.
    case send

    /// For a message.
    case receive
}
