/// Which slots hold which connection, found without looking at the others.
///
/// Slots whose keys fall together form a chain. A stranger cannot choose keys that do, since which do
/// depends on a secret.
struct KeyIndex {
    /// What stands where there is no slot.
    private static let none: Int32 = -1

    private let secret: HashKey
    private let localAddress: UInt32

    /// The first slot of each chain.
    private var heads: [Int32]

    /// The slot after each slot in its chain.
    private var links: [Int32]

    /// An empty index of `slotCount` slots.
    init(slotCount: Int, secret: HashKey, localAddress: UInt32) {
        self.secret = secret
        self.localAddress = localAddress
        heads = [Int32](repeating: Self.none, count: slotCount)
        links = [Int32](repeating: Self.none, count: slotCount)
    }

    /// The first slot that may hold `key` and for which `holds` says so, or nil when there is none.
    func slot(of key: ConnectionKey, where holds: (Int) -> Bool) -> Int? {
        var slot = heads[chain(of: key)]

        while slot != Self.none {
            if holds(Int(slot)) {
                return Int(slot)
            }

            slot = links[Int(slot)]
        }

        return nil
    }

    /// Has `slot` be found by `key`.
    ///
    /// - Precondition: the slot is not in the index.
    mutating func insert(_ slot: Int, for key: ConnectionKey) {
        let chain = chain(of: key)
        links[slot] = heads[chain]
        heads[chain] = Int32(slot)
    }

    /// Has `slot` no longer be found by `key`.
    ///
    /// - Precondition: it was inserted for that key.
    mutating func remove(_ slot: Int, for key: ConnectionKey) {
        let chain = chain(of: key)

        guard heads[chain] != Int32(slot) else {
            heads[chain] = links[slot]
            return
        }

        var previous = Int(heads[chain])

        while links[previous] != Int32(slot) {
            previous = Int(links[previous])
        }

        links[previous] = links[slot]
    }

    private func chain(of key: ConnectionKey) -> Int {
        Int(key.hash(with: secret, localAddress: localAddress, for: .lookup) % UInt64(heads.count))
    }
}
