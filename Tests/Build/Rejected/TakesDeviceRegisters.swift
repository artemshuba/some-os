// expect-error: 'takeRegisters' is inaccessible due to 'internal' protection level
import Drivers
import Support

/// Claims a device from the inventory and takes its registers from outside `Drivers`, as the
/// portable kernel would to write to a device behind its driver's back. Compiled with the kernel's
/// flags, this file must fail: claiming is public, but taking a device's registers is internal to
/// `Drivers`, so only a driver ever holds a register window.
///
/// `make test-fixture` compiles it as far as SIL and expects the error on its first line. Without
/// the call to `takeRegisters` it compiles cleanly. It is never part of the kernel.
public func takeRegistersBehindTheDriver<Source: ByteSource>(
    from devices: inout DeviceInventory<Source>
) throws(DiscoveryError) {
    var device = try devices.claim(compatibleWith: "arm,cortex-a15-gic")
    _ = try device.takeRegisters(0)
}
