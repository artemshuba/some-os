// expect-error: has no member 'store'
import Drivers

/// A register value for the fixture: 32 bits with no meaning.
public struct Word: RegisterValue {
    /// The bits.
    public let rawValue: UInt32

    /// Takes the bits as they are.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
}

/// Writes a register its driver declared read-only, as a driver would write `GICC_IAR` by mistake.
/// Compiled with the kernel's flags, this file must fail: a ``ReadOnlyRegister`` has `load` and no
/// `store`, so the direction a register is taken in holds for every later use.
///
/// `make test-fixture` compiles it and expects the error on its first line. With `load()` in place
/// of the `store`, it compiles cleanly. It is never part of the kernel.
public func writeReadOnly(in region: borrowing MMIORegion) {
    let register: ReadOnlyRegister<Word> = region.readOnlyRegister(at: 0)
    register.store(Word(rawValue: 1))
}
