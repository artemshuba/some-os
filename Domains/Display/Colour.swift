/// A colour of the screen, a byte for each of red, green and blue.
struct Colour: Equatable {
    /// Black, every channel off.
    static var black: Colour {
        Colour(red: none, green: none, blue: none)
    }

    /// White, every channel full.
    static var white: Colour {
        Colour(red: full, green: full, blue: full)
    }

    /// A channel at its full value.
    private static let full: UInt8 = 0xff

    /// A channel off.
    private static let none: UInt8 = 0

    let red: UInt8
    let green: UInt8
    let blue: UInt8

    /// This colour with `share` parts in `whole` of `other` over it, each channel rounded to the
    /// nearest; `share` lies in `0...whole`.
    func covered(by other: Colour, share: Int, of whole: Int) -> Colour {
        Colour(
            red: Self.mix(red, other.red, share: share, of: whole),
            green: Self.mix(green, other.green, share: share, of: whole),
            blue: Self.mix(blue, other.blue, share: share, of: whole))
    }

    /// One channel `under`, with `share` parts in `whole` of `over` on it, rounded to the nearest.
    private static func mix(_ under: UInt8, _ over: UInt8, share: Int, of whole: Int) -> UInt8 {
        let sum = Int(under) * (whole - share) + Int(over) * share
        return UInt8((sum + whole / 2) / whole)
    }
}
