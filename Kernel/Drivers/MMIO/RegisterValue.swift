/// A Swift type that gives the 32 bits of one device register their meaning.
///
/// Each register of a driver gets its own conforming type, usually an `OptionSet` for a register of
/// flags, so a value meant for one register cannot be stored into another: the mistake is a type
/// error, not a misbehaving device.
public protocol RegisterValue {
    /// Interprets the bits read from the register.
    init(rawValue: UInt32)

    /// The bits to write to the register.
    var rawValue: UInt32 { get }
}
