import Platform
import Support

/// The devices the device tree describes, each of which can be claimed once.
///
/// There is one inventory, made from the boot authority's ``DeviceGrant``. It hands out the
/// children of the tree's root; a device behind a bus that translates addresses is not reachable
/// yet. A driver names what it can drive, by a `compatible` string, and gets the next enabled node
/// nobody has claimed: there is no lookup by path or by address. Claiming is internal to `Drivers`:
/// the portable kernel passes the inventory `inout` to a driver's initializer, or to
/// ``InterruptLine/init(discoveredIn:ofDeviceCompatibleWith:at:)`` for a device whose driver is in
/// the CPU layer, and never holds a device itself.
///
/// It keeps one bit per child of the root, in the blob's order, set once the child is claimed, and
/// the range of the early console's registers while the early console has an owner, so that no
/// device is given a window over them (`Platform.earlyConsoleRegisters`, the one assumption about
/// the board's devices). The discovered console's initializer lifts that reservation when it takes
/// the early console's place.
///
/// - Context: Early boot. Claiming walks the tree and takes no lock; the inventory is held `inout`
///   by whoever brings devices up.
public struct DeviceInventory<Source: ByteSource>: ~Copyable {
    /// How many children of the root each word of the claimed set tracks: one per bit.
    private static var childrenPerWord: Int { UInt64.bitWidth }

    /// How many children of the root the inventory tracks: two words of bits. QEMU's `virt` machine
    /// has 49 (observed in its device tree with the test's flags); a node beyond the limit is
    /// refused with ``DiscoveryError/tooManyDevices`` rather than passed silently.
    private static var capacity: Int { 2 * childrenPerWord }

    /// The tree the devices are described in.
    private let tree: DeviceTree<Source>

    /// The claimed set's bits for children 0 to 63 of the root.
    private var claimedLow: UInt64 = 0

    /// The claimed set's bits for children 64 to 127 of the root.
    private var claimedHigh: UInt64 = 0

    /// The early console's registers while it has an owner, which no device may be given; nil once
    /// the discovered console has taken its place.
    private var reservedForEarlyConsole: Range<PhysicalAddress>? = Platform.earlyConsoleRegisters

    /// Makes the inventory of the devices `tree` describes. Nothing is claimed yet.
    ///
    /// The grant carries no data: consuming it is what makes this inventory the only one.
    ///
    /// - Context: Early boot.
    public init(_ grant: consuming DeviceGrant, describedBy tree: DeviceTree<Source>) {
        self.tree = tree
    }

    /// Claims the first enabled, unclaimed child of the root that is compatible with `name`.
    ///
    /// - Throws: ``DiscoveryError/noSuchDevice`` when there is none, which is also the answer for
    ///   the only such device once it was claimed; ``DiscoveryError/tooManyDevices`` when the first
    ///   such child lies beyond what the inventory tracks. Nothing is claimed then.
    /// - Important: Internal to `Drivers`, so that only a driver takes a device away from the
    ///   inventory, and with it the device's registers and interrupts.
    /// - Context: Early boot.
    mutating func claim(compatibleWith name: StaticString) throws(DiscoveryError) -> Device<Source> {
        var children = tree.root.children
        var index = 0

        while let node = children.next() {
            if node.isCompatible(with: name) && node.isEnabled {
                guard index < Self.capacity else {
                    throw .tooManyDevices
                }

                if !isClaimed(index) {
                    markClaimed(index)
                    return Device(node: node, reservedForEarlyConsole: reservedForEarlyConsole)
                }
            }

            index += 1
        }

        throw .noSuchDevice
    }

    /// Lifts the early console's reservation, so its registers can be handed out.
    ///
    /// - Important: Only for the discovered console's initializer, after it has consumed the early
    ///   console: the reservation is what keeps a device from getting a second window over the
    ///   early console's registers while it has an owner.
    mutating func releaseEarlyConsoleRegisters() {
        reservedForEarlyConsole = nil
    }

    /// Which word of the claimed set holds child `index`'s bit, and which bit of it.
    private static func position(of index: Int) -> (word: Int, bit: Int) {
        let (word, bit) = index.quotientAndRemainder(dividingBy: childrenPerWord)
        return (word, bit)
    }

    /// Whether child `index` of the root, below ``capacity``, has been claimed.
    private func isClaimed(_ index: Int) -> Bool {
        let (word, bit) = Self.position(of: index)
        let claimed = word == 0 ? claimedLow : claimedHigh
        return claimed & (1 << UInt64(bit)) != 0
    }

    /// Marks child `index` of the root, below ``capacity``, as claimed.
    private mutating func markClaimed(_ index: Int) {
        let (word, bit) = Self.position(of: index)
        if word == 0 {
            claimedLow |= 1 << UInt64(bit)
        } else {
            claimedHigh |= 1 << UInt64(bit)
        }
    }
}
