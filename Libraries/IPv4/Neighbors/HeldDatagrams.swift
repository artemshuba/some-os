/// Datagrams that wait until the Ethernet address of their next hop is known.
///
/// One waits for each neighbor, the latest (RFC 1122, 2.3.2.2), in memory taken when the store is
/// made.
struct HeldDatagrams {
    /// What a taken place holds.
    private struct Place {
        let nextHop: IPv4Address
        let byteCount: Int
    }

    /// The most bytes of a datagram.
    private let placeByteCount: Int

    /// The places, nil where free.
    private var places: [Place?]

    /// The datagrams' bytes, those of each place after those of the one before.
    private var bytes: [UInt8]

    /// Every place, free or taken.
    var indices: Range<Int> { places.indices }

    /// Room for `count` datagrams of at most `byteCount` bytes.
    init(count: Int, byteCount: Int) {
        placeByteCount = byteCount
        places = [Place?](repeating: nil, count: count)
        bytes = [UInt8](repeating: 0, count: count * byteCount)
    }

    /// The neighbor the datagram in place `index` waits for, or nil when the place is free.
    func nextHop(at index: Int) -> IPv4Address? {
        places[index]?.nextHop
    }

    /// Whether a datagram for `nextHop` can be held.
    func hasRoom(for nextHop: IPv4Address) -> Bool {
        place(for: nextHop) != nil
    }

    /// Holds a copy of `datagram`, in place of the one that waited for the same neighbor.
    ///
    /// Returns whether one was replaced, and is lost.
    ///
    /// - Precondition: ``hasRoom(for:)`` says yes, and the datagram is no longer than a place.
    mutating func hold(_ datagram: Span<UInt8>, for nextHop: IPv4Address) -> Bool {
        guard let index = place(for: nextHop), datagram.count <= placeByteCount else {
            preconditionFailure("a datagram is held only where it fits")
        }

        let replaces = places[index] != nil
        let start = index * placeByteCount

        for offset in datagram.indices {
            bytes[start + offset] = datagram[offset]
        }

        places[index] = Place(nextHop: nextHop, byteCount: datagram.count)

        return replaces
    }

    /// Moves the datagram in place `index` to the start of `output`. Returns its length.
    ///
    /// - Precondition: the place is taken, and the datagram fits.
    mutating func release(at index: Int, into output: inout MutableSpan<UInt8>) -> Int {
        guard let place = places[index] else {
            preconditionFailure("a free place holds no datagram")
        }

        let start = index * placeByteCount
        output.copy(bytes.span.extracting(start..<start + place.byteCount), to: 0)
        places[index] = nil

        return place.byteCount
    }

    /// Drops the datagram that waits for `nextHop`. Returns whether there was one.
    mutating func discard(for nextHop: IPv4Address) -> Bool {
        guard let index = places.firstIndex(where: { $0?.nextHop == nextHop }) else {
            return false
        }

        places[index] = nil
        return true
    }

    /// The place of the datagram for `nextHop`, else a free one, else nil.
    private func place(for nextHop: IPv4Address) -> Int? {
        places.firstIndex { $0?.nextHop == nextHop } ?? places.firstIndex { $0 == nil }
    }
}
