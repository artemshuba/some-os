// expect-error: used after consume
import SwiftOS

/// Hands a console to another domain, then writes to it as if it were still its own.
func handOver(_ outbox: borrowing Sender<Console>, _ console: consuming Console) async throws(ChannelError) {
    try await outbox.send(console)
    await console.write("still mine")
}
