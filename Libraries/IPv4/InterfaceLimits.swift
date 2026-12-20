/// How much an interface remembers and how long it waits. The memory is taken once, when the
/// interface is made.
public struct InterfaceLimits: Equatable, Sendable {
    /// How many hosts of the link it knows the Ethernet addresses of at once.
    public let neighborCount: Int

    /// How many datagrams wait for a neighbor's Ethernet address at once, one for each neighbor.
    /// Each place takes ``IPv4Interface/maximumTransmissionUnit`` bytes.
    public let heldDatagramCount: Int

    /// How long a neighbor's address is used without hearing it again. About a minute is usual
    /// (RFC 1122, 2.3.2.1).
    public let neighborLifetimeNanoseconds: UInt64

    /// How long a request waits for its answer before the next one: a second, so that no host is
    /// asked for more often (RFC 1122, 2.3.2.1).
    public let requestIntervalNanoseconds: UInt64

    /// How many requests go unanswered before the neighbor counts as absent.
    public let requestCount: Int

    /// These limits, or nil when one is zero or negative, or when there are not more neighbors than
    /// held datagrams: a neighbor is asked for each of those, and one place more means that a known
    /// address survives all of them.
    ///
    /// The places left over are what ``IPv4Interface/prepareRoute(to:now:)`` may ask for neighbors with.
    /// With no more than one, only hosts whose addresses are known already take TCP segments.
    public init?(
        neighborCount: Int = 32, heldDatagramCount: Int = 4, neighborLifetimeNanoseconds: UInt64 = 60_000_000_000,
        requestIntervalNanoseconds: UInt64 = 1_000_000_000, requestCount: Int = 3
    ) {
        guard heldDatagramCount > 0, neighborCount > heldDatagramCount, requestCount > 0,
            neighborLifetimeNanoseconds > 0, requestIntervalNanoseconds > 0
        else {
            return nil
        }

        self.neighborCount = neighborCount
        self.heldDatagramCount = heldDatagramCount
        self.neighborLifetimeNanoseconds = neighborLifetimeNanoseconds
        self.requestIntervalNanoseconds = requestIntervalNanoseconds
        self.requestCount = requestCount
    }
}
