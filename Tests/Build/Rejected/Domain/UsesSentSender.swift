// expect-error: used after consume
import SwiftOS

/// Sends a sender away, then sends on it as if it were still its own.
func sendTwice(_ outbox: borrowing Sender<Sender<Int>>, _ sender: consuming Sender<Int>) async throws(ChannelError) {
    try await outbox.send(sender)
    try await sender.send(1)
}
