// expect-error: consumed more than once
import SwiftOS

/// Keeps a copy of a receiver while handing it on, so that two would receive one channel.
func keepACopy(_ outbox: borrowing Sender<Receiver<Int>>, _ receiver: consuming Receiver<Int>)
    async throws(ChannelError)
{
    let copy = receiver
    try await outbox.send(receiver)
    _ = try await copy.receive()
}
