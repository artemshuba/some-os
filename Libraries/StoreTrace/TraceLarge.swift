/// A large value: whose bytes lie where in it.
///
/// Every write has a seed of its own, and the bytes it puts at a place are that seed's at the same place.
public struct TraceLarge: Equatable, Sendable {
    /// Bytes of one write.
    private struct Part: Equatable, Sendable {
        /// Where they end, and the next begin.
        var end: UInt64

        /// The write's seed.
        let seed: UInt64
    }

    /// The parts, from the first byte on, each after the one before.
    private var parts: [Part] = []

    /// How many bytes it has.
    public var byteCount: UInt64 { parts.last?.end ?? 0 }

    /// An empty one.
    init() {}

    /// Whether `bytes` are the value's from `offset` on.
    public func holds(_ bytes: Span<UInt8>, at offset: UInt64) -> Bool {
        var index = 0

        for part in parts where part.end > offset + UInt64(index) && index < bytes.count {
            let end = min(bytes.count, Int(part.end - offset))
            let place = offset + UInt64(index)

            guard TraceBytes.match(bytes, index..<end, seed: part.seed, from: place) else {
                return false
            }

            index = end
        }

        return index == bytes.count
    }

    /// Puts `count` bytes of `seed` from `offset` on, over what is there and past its end.
    mutating func write(_ count: Int, seed: UInt64, at offset: UInt64) {
        let end = offset + UInt64(count)
        var changed: [Part] = []

        for part in parts where changed.last?.end ?? 0 < offset {
            changed.append(Part(end: min(part.end, offset), seed: part.seed))
        }

        if count > 0 {
            changed.append(Part(end: end, seed: seed))
        }

        for part in parts where part.end > end {
            changed.append(part)
        }

        parts = changed
    }

    /// Leaves the first `byteCount` bytes alone.
    mutating func truncate(to byteCount: UInt64) {
        var kept: [Part] = []

        for part in parts where kept.last?.end ?? 0 < byteCount {
            kept.append(Part(end: min(part.end, byteCount), seed: part.seed))
        }

        parts = kept
    }
}
