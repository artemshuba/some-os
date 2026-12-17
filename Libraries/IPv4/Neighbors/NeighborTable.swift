/// The Ethernet addresses of the link's hosts, and the questions about those not known yet.
///
/// An address is forgotten some time after it was last heard (RFC 1122, 2.3.2.1). The table never
/// grows past its limit: a new host takes the place of the one heard longest ago.
struct NeighborTable {
    /// What is to be done about a neighbor that has not answered.
    enum Step: Equatable {
        /// Ask for it again.
        case request(IPv4Address)

        /// Every request went unanswered. The neighbor is forgotten.
        case giveUp(IPv4Address)
    }

    /// What is known of a neighbor.
    private enum State {
        /// Nothing: so many requests went out, and the next step is due at `nextStepAt`.
        case unresolved(requestCount: Int, nextStepAt: MonotonicInstant)

        /// Its address, for use before `expiresAt`.
        case resolved(HardwareAddress, expiresAt: MonotonicInstant)
    }

    /// One neighbor.
    private struct Neighbor {
        let address: IPv4Address
        var state: State
    }

    private let limits: InterfaceLimits

    /// The neighbors, in no order.
    private var neighbors: [Neighbor] = []

    /// When ``nextStep(now:)`` has something to do, or nil when no neighbor is asked for.
    var nextDeadline: MonotonicInstant? {
        var earliest: MonotonicInstant?

        for neighbor in neighbors {
            guard case .unresolved(_, let nextStepAt) = neighbor.state else {
                continue
            }

            earliest = earliest.map { min($0, nextStepAt) } ?? nextStepAt
        }

        return earliest
    }

    /// An empty table with room for the neighbors `limits` allow.
    init(limits: InterfaceLimits) {
        self.limits = limits
        neighbors.reserveCapacity(limits.neighborCount)
    }

    /// The Ethernet address of the neighbor at `address`, or nil when it is not known or too old.
    func hardwareAddress(of address: IPv4Address, now: MonotonicInstant) -> HardwareAddress? {
        guard let index = index(of: address),
            case .resolved(let hardwareAddress, let expiresAt) = neighbors[index].state,
            now < expiresAt
        else {
            return nil
        }

        return hardwareAddress
    }

    /// Starts asking for the neighbor at `address`, the first request due at once. Changes nothing
    /// when it is asked for already.
    ///
    /// - Precondition: the neighbor's address is not known, and fewer are asked for than there is
    ///   room for.
    mutating func resolve(_ address: IPv4Address, now: MonotonicInstant) {
        let state = State.unresolved(requestCount: 0, nextStepAt: now)

        guard let index = index(of: address) else {
            add(Neighbor(address: address, state: state))
            return
        }

        if case .resolved = neighbors[index].state {
            neighbors[index].state = state
        }
    }

    /// Takes the address a neighbor said it has.
    ///
    /// A host not in the table is added only when `addsNeighbor` says so, as after a question from
    /// it, which an exchange is likely to follow (RFC 826, "Packet Reception").
    ///
    /// Returns whether the table took it.
    mutating func learn(
        _ hardwareAddress: HardwareAddress, of address: IPv4Address, addsNeighbor: Bool, now: MonotonicInstant
    ) -> Bool {
        let expiresAt = now.advanced(byNanoseconds: limits.neighborLifetimeNanoseconds)
        let state = State.resolved(hardwareAddress, expiresAt: expiresAt)

        if let index = index(of: address) {
            // Expired entries still occupy table slots, but no longer count as known neighbors.
            if !addsNeighbor, case .resolved(_, let expiresAt) = neighbors[index].state, now >= expiresAt {
                return false
            }

            neighbors[index].state = state
            return true
        }

        if addsNeighbor {
            add(Neighbor(address: address, state: state))
        }

        return addsNeighbor
    }

    /// The next step that is due, taken as done, or nil when none is.
    mutating func nextStep(now: MonotonicInstant) -> Step? {
        for index in neighbors.indices {
            guard case .unresolved(let requestCount, let nextStepAt) = neighbors[index].state, nextStepAt <= now else {
                continue
            }

            let address = neighbors[index].address

            guard requestCount < limits.requestCount else {
                neighbors.remove(at: index)
                return .giveUp(address)
            }

            let answerDue = now.advanced(byNanoseconds: limits.requestIntervalNanoseconds)
            neighbors[index].state = .unresolved(requestCount: requestCount + 1, nextStepAt: answerDue)
            return .request(address)
        }

        return nil
    }

    private func index(of address: IPv4Address) -> Int? {
        neighbors.firstIndex { $0.address == address }
    }

    /// Adds a neighbor, in place of the known one that expires first when the table is full. The
    /// neighbors asked for stay, as a datagram waits for each.
    private mutating func add(_ neighbor: Neighbor) {
        guard neighbors.count == limits.neighborCount else {
            neighbors.append(neighbor)
            return
        }

        var oldest: (index: Int, expiresAt: MonotonicInstant)?

        for index in neighbors.indices {
            guard case .resolved(_, let expiresAt) = neighbors[index].state else {
                continue
            }

            if oldest.map({ expiresAt < $0.expiresAt }) ?? true {
                oldest = (index, expiresAt)
            }
        }

        guard let oldest else {
            preconditionFailure("every neighbor in the table is asked for")
        }

        neighbors[oldest.index] = neighbor
    }
}
