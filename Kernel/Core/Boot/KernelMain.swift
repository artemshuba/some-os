import Arch
import Drivers
import Support

/// The line the kernel prints when it has booted as far as it can: the boot test's pass marker.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` matches this exact line as its
/// `PASS_MARKER`. Change both together.
private let bootPassMarker: StaticString = "SwiftOS: BOOT PASS"

/// The start of the banner line, which every kernel prints once Swift runs, before the line says
/// where the kernel runs.
///
/// Part of the boot-test interface: the hang test requires a line that starts with this text,
/// `BANNER_LINE_START` in the Makefile, so a kernel that hangs before Swift runs does not pass for
/// the deliberate halt. Change both together.
private let bannerLineStart: StaticString = "SwiftOS: running on "

/// The start of the memory line, before the stretch of RAM the device tree describes.
///
/// Part of the boot-test interface: the boot and memory tests require a line that starts with this
/// text and the stretch, `BOOT_MEMORY_LINE` and `LARGER_MEMORY_LINE` in the Makefile. Change them
/// together.
private let memoryLineStart: StaticString = "SwiftOS: memory "

/// What the memory line says when the device tree describes no memory.
private let memoryNotDescribed: StaticString = "not described"

/// The reason the kernel built with `-D SELFTEST_PANIC` gives for its deliberate panic.
///
/// Part of the boot-test interface: the panic test accepts a panic with exactly this reason,
/// `SELFTEST_PANIC_REASON` in the Makefile, and no other. Change both together.
private let deliberatePanicReason: StaticString = "deliberate panic for the boot test"

/// The first Swift code to run. The bottom layer calls it once, on the boot stack.
///
/// It takes the boot's one authority over the machine, opens the early console with the
/// authority's grant for it, checks that the machine started the kernel in a state it supports,
/// and says where it runs. Then it reads the device tree and takes from it what the machine has
/// (`discoverMachine`), and ends the boot (`endBoot`): the normal kernel prints the boot test's
/// pass marker and powers the machine off.
///
/// Self-test variants end otherwise, so the boot tests can show that each ending is told apart from
/// a pass: `-D SELFTEST_HANG`, `-D SELFTEST_TRAP` and `-D SELFTEST_FAULT` hang, fail a run-time
/// check or fault the CPU after the banner; `-D SELFTEST_SECOND_OWNER` claims the console a second
/// time; `-D SELFTEST_PANIC` panics in place of the pass marker.
///
/// - Context: Early boot. Never returns.
@c(kernelMain)
public func kernelMain() -> Never {
    // Nothing else may take the authority, so finding it gone means the kernel's own wiring is
    // wrong. The panic still prints: it takes the console over without a grant.
    guard let authority = BootAuthority.takeOnce() else {
        panic("the boot authority was already taken")
    }

    var console = EarlyConsole.open(authority.earlyConsole)
    verifyStartState()
    writeBanner(to: &console)

    #if SELFTEST_HANG
        Machine.halt()
    #elseif SELFTEST_TRAP
        // A failed run-time check, which the compiler turns into a trap instruction: the trap test
        // requires the fault line of a failed run-time check, whose pc is this line.
        preconditionFailure("deliberate trap for the boot test")
    #elseif SELFTEST_FAULT
        // Half a line, then a CPU fault: the fault test requires this exact text as a line of its
        // own, then the fault line of a data abort.
        console.write("SwiftOS: about to read ")
        Machine.faultOnPurpose()
    #else
        endBoot(writingTo: discoverMachine(with: authority.devices, replacing: console))
    #endif
}

// MARK: - Before the device tree

/// Checks that the machine started the kernel in a state it supports, and panics with what is
/// wrong otherwise.
///
/// - Context: Early boot.
private func verifyStartState() {
    do {
        try Machine.verifyStartState()
    } catch {
        panic(error.reason)
    }
}

/// Writes the banner line: where the kernel runs.
///
/// - Context: Early boot.
private func writeBanner(to console: inout Console) {
    console.write(bannerLineStart)
    Machine.writeDescription(to: &console)
    console.write("\n")
}

// MARK: - From the device tree

/// Reads the device tree and takes from it what the machine has; returns the discovered console.
///
/// The device tree is checked, the firmware's conduit taken from it, and the inventory of its
/// devices made with the authority's `grant`. The discovered console then takes the place of
/// `earlyConsole`, and the memory line says how much RAM the tree describes.
///
/// - Context: Early boot.
private func discoverMachine(with grant: consuming DeviceGrant, replacing earlyConsole: consuming Console) -> Console {
    let tree = readDeviceTree()
    adoptFirmware(describedBy: tree)

    var devices = DeviceInventory(grant, describedBy: tree)
    var console = discoverConsole(in: &devices, replacing: earlyConsole)

    #if SELFTEST_SECOND_OWNER
        // The one console node is claimed already, so the inventory must refuse a second owner:
        // the second-owner test requires the panic of a device the tree does not have.
        console = discoverConsole(in: &devices, replacing: console)
    #endif

    writeMemoryLine(tree.memory, to: &console)
    return console
}

/// Ends a boot that got as far as it can: prints the pass marker and powers the machine off. The
/// kernel built with `-D SELFTEST_PANIC` panics here instead.
///
/// - Context: Early boot. Never returns.
private func endBoot(writingTo console: consuming Console) -> Never {
    #if SELFTEST_PANIC
        panic(deliberatePanicReason)
    #else
        console.write(bootPassMarker)
        console.write("\n")
        Machine.powerOff()
    #endif
}

/// The device tree the platform's loader left, checked; panics with what is wrong with it
/// otherwise.
///
/// - Context: Early boot.
private func readDeviceTree() -> DeviceTree<DeviceTreeBlob> {
    do {
        return try DeviceTree(Machine.deviceTreeBlob())
    } catch {
        panic(error.reason)
    }
}

/// Has the firmware's later calls, the power-off among them, use the conduit `tree` names; panics
/// when the tree names none the kernel knows.
///
/// - Context: Early boot.
private func adoptFirmware(describedBy tree: DeviceTree<DeviceTreeBlob>) {
    do {
        try Machine.adoptFirmware(describedBy: tree)
    } catch {
        panic(error.reason)
    }
}

/// The console claimed from `devices` in place of `earlyConsole`; panics when the tree has no
/// console the kernel can drive.
///
/// - Context: Early boot.
private func discoverConsole(
    in devices: inout DeviceInventory<DeviceTreeBlob>,
    replacing earlyConsole: consuming Console
) -> Console {
    do {
        return try Console(discoveredIn: &devices, replacing: earlyConsole)
    } catch {
        panic(error.reason)
    }
}

/// Writes the memory line: the stretch of RAM the device tree describes, as two full-width
/// hexadecimal addresses, or that it describes none.
///
/// - Context: Early boot.
private func writeMemoryLine(_ memory: Range<PhysicalAddress>?, to console: inout Console) {
    console.write(memoryLineStart)

    if let memory {
        console.write(hex: memory.lowerBound.rawValue)
        console.write("..<")
        console.write(hex: memory.upperBound.rawValue)
    } else {
        console.write(memoryNotDescribed)
    }

    console.write("\n")
}
