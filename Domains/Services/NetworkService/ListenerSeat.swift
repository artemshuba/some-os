import Transport
import someOS

/// What the service keeps of a port that a server listens on: the relay of its offers, and the offer
/// that waits for a connection.
final class ListenerSeat {
    let port: UInt16

    /// The number of the listener's events.
    let serial: UInt32

    let relay: Task<Void, Never>

    /// The ends of the stream that the server waits to accept.
    var offer: StreamOffer?

    init(port: UInt16, serial: UInt32, relay: Task<Void, Never>) {
        self.port = port
        self.serial = serial
        self.relay = relay
        offer = nil
    }
}
