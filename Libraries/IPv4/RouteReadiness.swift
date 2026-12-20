/// Whether a packet to some host can leave now.
public enum RouteReadiness: Equatable, Sendable {
    /// It can: the Ethernet address of its next hop is known.
    case ready

    /// Its next hop is being asked for. ``IPv4Interface/takeRouteChange()`` says when that is over.
    case resolving

    /// No way leads there, or the next hop did not answer, or too many others are asked for. The answer
    /// may be another in a second.
    case unreachable
}
