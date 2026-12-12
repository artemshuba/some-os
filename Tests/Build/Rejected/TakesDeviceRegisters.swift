// expect-error: 'claim' is inaccessible due to 'internal' protection level
import Drivers
import Support

/// Claims a device from the inventory and takes its registers and an interrupt from outside
/// `Drivers`, as the portable kernel would to write to a device behind its driver's back, or to
/// take a device away from its driver. Compiled with the kernel's flags, this file must fail:
/// claiming a device, and taking its registers or interrupts, are internal to `Drivers`, so only a
/// driver ever holds a device or a register window.
///
/// `make test-fixture` compiles it as far as SIL and expects the error on its first line, the
/// first of the three refusals. It is never part of the kernel.
public func takeRegistersBehindTheDriver<Source: ByteSource>(
    from devices: inout DeviceInventory<Source>
) throws(DiscoveryError) {
    var device = try devices.claim(compatibleWith: "arm,cortex-a15-gic")
    _ = try device.takeRegisters(0)
    _ = try device.takeInterrupt(0)
}
