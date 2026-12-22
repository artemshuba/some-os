import someOS

/// What the network service is given for a port that a server listens on: the port, how many
/// connections it may have, and where the server's offers of streams come.
///
/// A grant for a port that has one takes its place. When the server lets its ``StreamListener`` go,
/// the port takes no more connections, and those nobody accepted are reset.
@frozen
public struct ListenerGrant: ~Copyable, Transferable {
    public let port: UInt16

    /// How many connections the port may have at once, whether the server accepted them or not.
    public let connectionLimit: Int

    /// The offers, one for each stream that the server waits to accept.
    public let offers: Receiver<StreamOffer>

    public init(port: UInt16, connectionLimit: Int, offers: consuming Receiver<StreamOffer>) {
        self.port = port
        self.connectionLimit = connectionLimit
        self.offers = offers
    }

    /// A grant carries the capability of its offers.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { grant, visit in
            Receiver<StreamOffer>.transferWitness.visitSlots(grant.offers, visit)
        }
    }
}
