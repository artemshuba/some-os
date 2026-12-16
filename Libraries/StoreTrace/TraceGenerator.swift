/// Makes the steps of a trace, the same for the same seed.
public struct TraceGenerator: Sendable {
    /// Which steps a trace has.
    public enum Mix: Sendable {
        /// What clients do, and nothing else.
        case clients

        /// That, beside making room and scrubs, and all that can go wrong.
        case everything
    }

    /// A kind of step, and how many of a trace's steps are of it, out of all weights together.
    private struct Share {
        /// The kind.
        let kind: TraceStep.Kind

        /// Its weight.
        let weight: Int
    }

    /// How often each thing clients do is done.
    private static var clientShares: [Share] {
        [
            Share(kind: .begin, weight: 8), Share(kind: .open, weight: 5), Share(kind: .close, weight: 3),
            Share(kind: .check, weight: 4), Share(kind: .put, weight: 24), Share(kind: .write, weight: 8),
            Share(kind: .truncate, weight: 2), Share(kind: .rename, weight: 4), Share(kind: .remove, weight: 5),
            Share(kind: .restore, weight: 2), Share(kind: .commit, weight: 14),
        ]
    }

    /// How often everything else happens.
    private static var otherShares: [Share] {
        [
            Share(kind: .reclaim, weight: 20), Share(kind: .scrub, weight: 12), Share(kind: .publish, weight: 1),
            Share(kind: .settle, weight: 1), Share(kind: .losePower, weight: 1), Share(kind: .refuse, weight: 3),
            Share(kind: .damage, weight: 2), Share(kind: .destroy, weight: 1), Share(kind: .stop, weight: 3),
        ]
    }

    /// What the next number is made from.
    private var state: UInt64

    /// The kinds there are, and their weights.
    private let shares: [Share]

    /// All weights together.
    private let totalWeight: Int

    /// Whether things go wrong.
    private let hasFaults: Bool

    /// The step made last.
    private var last = TraceStep.Kind.check

    /// The steps of `seed`, of the kinds that `mix` has.
    public init(seed: UInt64, mix: Mix) {
        state = seed
        shares = mix == .clients ? Self.clientShares : Self.clientShares + Self.otherShares
        totalWeight = shares.reduce(0) { $0 + $1.weight }
        hasFaults = mix == .everything
    }

    /// The next step.
    public mutating func next() -> TraceStep {
        var left = Int(number() % UInt64(totalWeight))
        var kind = TraceStep.Kind.check

        for share in shares {
            if left < share.weight {
                kind = share.kind
                break
            }

            left -= share.weight
        }

        if hasFaults, let follower = Self.follower(of: last), Int(number() % UInt64(follower.weight)) == 0 {
            kind = follower.kind
        }

        last = kind
        let choice = number()
        return TraceStep(
            kind, session: UInt8(truncatingIfNeeded: choice), UInt16(truncatingIfNeeded: choice >> 8),
            UInt32(truncatingIfNeeded: choice >> 32))
    }

    /// The next `count` steps.
    public mutating func steps(_ count: Int) -> [TraceStep] {
        var steps: [TraceStep] = []

        for _ in 0..<count {
            steps.append(next())
        }

        return steps
    }

    /// What hurts most right after `kind`, one time of as many as its weight says: a loss of power while something is
    /// published, or while the store recovers from one, and a refusal in a commit.
    private static func follower(of kind: TraceStep.Kind) -> Share? {
        switch kind {
        case .commit: Share(kind: .losePower, weight: 10)
        case .publish, .losePower: Share(kind: .losePower, weight: 4)
        case .refuse: Share(kind: .commit, weight: 2)
        default: nil
        }
    }

    /// The next number (SplitMix64).
    private mutating func number() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        return TraceBytes.mix(state)
    }
}
