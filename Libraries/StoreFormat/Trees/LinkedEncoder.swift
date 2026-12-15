/// Where the store's own objects write their encoding: a payload, and links that say where their
/// objects lie.
struct LinkedEncoder: ~Copyable {
    /// The payload and the links' digests.
    private var encoder = ObjectEncoder()

    /// Where the objects of the links lie, in the order of the links.
    private(set) var places: [LocationPair] = []

    /// The payload so far.
    var payload: [UInt8] { encoder.payload }

    /// The links' digests so far.
    var links: [Digest] { encoder.links }

    /// Writes `value`, its least significant byte first.
    mutating func write<Value: FixedWidthInteger>(_ value: Value) {
        encoder.write(value)
    }

    /// Writes `name`, 32 bytes.
    mutating func write(_ name: StoreName) {
        encoder.write(name)
    }

    /// Writes a link.
    mutating func write(_ link: StoredLink) {
        encoder.write(link: link.digest)
        places.append(link.places)
    }
}
