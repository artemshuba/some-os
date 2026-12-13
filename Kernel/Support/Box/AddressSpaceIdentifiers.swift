/// The address space identifiers boxes are tagged with, each held by one box at a time.
///
/// With `TCR_EL1.AS` clear an identifier is 8 bits (Arm DDI 0487 M.d, D24.2.193, AS bit 36). Zero
/// is the kernel's, the identifier of its own tables, under which only global entries are ever
/// made; boxes get 1 to 255. A released identifier may still have TLB entries; whoever releases it
/// invalidates them first.
public struct AddressSpaceIdentifiers {
    /// The largest identifier an 8-bit field holds.
    public static let largest: UInt16 = 255

    /// How many bits one word of the map holds.
    private static let bitsPerWord = 64

    /// One bit per identifier, set while it is held; four words cover 0 to 255.
    private var held: (UInt64, UInt64, UInt64, UInt64) = (1, 0, 0, 0)

    /// How many identifiers boxes hold, the kernel's not counted.
    public var heldCount: Int {
        held.0.nonzeroBitCount + held.1.nonzeroBitCount + held.2.nonzeroBitCount + held.3.nonzeroBitCount - 1
    }

    /// None held but the kernel's.
    public init() {}

    /// The lowest free identifier, now held; nil when all 255 are.
    public mutating func take() -> UInt16? {
        for identifier in 1...Self.largest where !isHeld(identifier) {
            setHeld(identifier, true)
            return identifier
        }

        return nil
    }

    /// Gives `identifier` back.
    ///
    /// - Important: Traps for the kernel's identifier and for one not held.
    public mutating func release(_ identifier: UInt16) {
        precondition(identifier != 0 && identifier <= Self.largest && isHeld(identifier), "a held box identifier")
        setHeld(identifier, false)
    }

    /// Whether `identifier` is held.
    public func isHeld(_ identifier: UInt16) -> Bool {
        word(of: identifier) & bit(of: identifier) != 0
    }

    /// The word of the map that holds `identifier`'s bit.
    private func word(of identifier: UInt16) -> UInt64 {
        switch Int(identifier) / Self.bitsPerWord {
        case 0: held.0
        case 1: held.1
        case 2: held.2
        default: held.3
        }
    }

    /// `identifier`'s bit within its word.
    private func bit(of identifier: UInt16) -> UInt64 {
        1 << UInt64(Int(identifier) % Self.bitsPerWord)
    }

    /// Sets or clears `identifier`'s bit.
    private mutating func setHeld(_ identifier: UInt16, _ isHeld: Bool) {
        let bit = bit(of: identifier)
        let word = isHeld ? word(of: identifier) | bit : word(of: identifier) & ~bit

        switch Int(identifier) / Self.bitsPerWord {
        case 0: held.0 = word
        case 1: held.1 = word
        case 2: held.2 = word
        default: held.3 = word
        }
    }
}
