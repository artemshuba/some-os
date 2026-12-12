// expect-error: initializer is inaccessible due to 'internal' protection level
import Drivers
import Support

/// Makes a register window over an address of its own choosing, from outside `Drivers`. Compiled
/// with the kernel's flags, this file must fail: `MMIORegion`'s initializer is internal to
/// `Drivers`, so no code above it can turn a number into the right to touch registers.
///
/// `make test-fixture` compiles it and expects the error on its first line. It is never part of the
/// kernel.
public func mint() -> MMIORegion {
    let start = PhysicalAddress(0x1000)
    return MMIORegion(identityMapped: start..<start.advanced(by: 0x1000))
}
