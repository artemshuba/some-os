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

/// The start of the translation line, which follows the banner and says how the kernel's image is
/// mapped.
///
/// Part of the boot-test interface: the boot test requires a line that starts with this text and
/// the image's first address, `TRANSLATION_LINE_START` in the Makefile. Change both together.
private let translationLineStart: StaticString = "SwiftOS: translation on: "

/// The start of the memory line, before the stretch of RAM the device tree describes.
///
/// Part of the boot-test interface: the boot and memory tests require a line that starts with this
/// text and the stretch, `BOOT_MEMORY_LINE` and `LARGER_MEMORY_LINE` in the Makefile. Change them
/// together.
private let memoryLineStart: StaticString = "SwiftOS: memory "

/// What the memory line says when the device tree describes no memory.
private let memoryNotDescribed: StaticString = "not described"

/// The start of the timer line, before the timer's interrupt ID, the counter's frequency and the
/// rate the timer ticks at.
///
/// Part of the boot-test interface: the boot test requires a line that starts with this text, the
/// ID of the timer's interrupt on the test machine and the words after it, `, counter at`:
/// `TIMER_LINE_START` in the Makefile, which holds all three. Change it with this text and with
/// ``writeTimerLine(interrupt:countsPerSecond:to:)``.
private let timerLineStart: StaticString = "SwiftOS: timer interrupt "

/// The start of a tick line, before the number of the tick.
///
/// Part of the boot-test interface: the boot test requires the line of the last tick,
/// `LAST_TICK_LINE` in the Makefile, which is this text and ``ticksBeforeEnd``. Change them
/// together.
private let tickLineStart: StaticString = "SwiftOS: tick "

/// How many times a second the timer interrupts the kernel: a tick every 10 ms, so the boot sees its
/// ticks in a fraction of a second, and the handler's cost stays negligible. Any rate up to the
/// counter's frequency works.
private let ticksPerSecond: UInt64 = 100

/// How many ticks the kernel waits for, printing each, before it ends the boot: enough to show the
/// interrupt is taken, served and returned from more than once.
///
/// Part of the boot-test interface: the boot tests require at least this many interrupts in QEMU's
/// log, `TICK_INTERRUPTS` in the Makefile, and the line of the last of them, `LAST_TICK_LINE`.
/// Change them together.
private let ticksBeforeEnd: UInt64 = 3

/// The reason the kernel built with `-D SELFTEST_PANIC` gives for its deliberate panic.
///
/// Part of the boot-test interface: the panic test accepts a panic with exactly this reason,
/// `SELFTEST_PANIC_REASON` in the Makefile, and no other. Change both together.
private let deliberatePanicReason: StaticString = "deliberate panic for the boot test"

/// The first Swift code to run. The bottom layer calls it once, on the boot stack.
///
/// It takes the boot's one authority over the machine, opens the early console with the
/// authority's grant for it, checks that the machine started the kernel in a state it supports,
/// and says where it runs. Then it reads the device tree and takes from it what the machine has,
/// up to a ticking timer whose interrupts the handler serves (`discoverMachine`), waits for a few
/// ticks (`waitForTicks`), and ends the boot (`endBoot`): the normal kernel prints the boot test's
/// pass marker and powers the machine off.
///
/// Self-test variants end otherwise, so the boot tests can show that each ending is told apart from
/// a pass: `-D SELFTEST_HANG`, `-D SELFTEST_TRAP` and `-D SELFTEST_FAULT` hang, fail a run-time
/// check or fault the CPU after the banner, and `-D SELFTEST_FAULT_NULL`, `_WRITE`, `_EXECUTE` and
/// `_OVERFLOW` take the other faults the kernel's mappings make; `-D SELFTEST_SECOND_OWNER` claims
/// the console a second time; `-D SELFTEST_PANIC` panics in place of the pass marker.
///
/// - Context: Early boot. Never returns.
@c(kernelMain)
public func kernelMain() -> Never {
    // The boot stub mapped only the kernel's own memory; no console, and so no panic, works before
    // this.
    Machine.prepareEarlyConsole()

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
        Machine.faultOnPurpose(.readUnmapped)
    #elseif SELFTEST_FAULT_NULL
        Machine.faultOnPurpose(.readNull)
    #elseif SELFTEST_FAULT_WRITE
        Machine.faultOnPurpose(.writeCode)
    #elseif SELFTEST_FAULT_EXECUTE
        Machine.faultOnPurpose(.executeData)
    #elseif SELFTEST_FAULT_OVERFLOW
        Machine.faultOnPurpose(.overflowStack)
    #else
        console = discoverMachine(
            with: authority.devices, memory: authority.memory, timer: authority.timer, replacing: console)
        waitForTicks(writingTo: &console)
        endBoot(writingTo: console)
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
    console.write(translationLineStart)
    Machine.writeTranslation(to: &console)
    console.write("\n")
}

// MARK: - From the device tree

/// Reads the device tree and takes from it what the machine has; returns the discovered console.
///
/// The device tree is checked, the firmware's conduit taken from it, and the inventory of its
/// devices made with the authority's `grant`. The discovered console then takes the place of
/// `earlyConsole`, and the memory line says how much RAM the tree describes. Last, the interrupt
/// controller and the timer's line are taken from the inventory and the timer with `timerGrant`,
/// and all three are handed to the interrupt handler (`startInterrupts`), so the timer ticks.
///
/// - Context: Early boot; interrupts are unmasked when it returns.
private func discoverMachine(
    with grant: consuming DeviceGrant,
    memory memoryGrant: consuming MemoryGrant,
    timer timerGrant: consuming TimerGrant,
    replacing earlyConsole: consuming Console
) -> Console {
    let tree = readDeviceTree()
    adoptFirmware(describedBy: tree)
    var memory = adoptMemory(memoryGrant, ram: tree.memory)

    var devices = DeviceInventory(grant, describedBy: tree)
    var console = discoverConsole(in: &devices, mappingInto: &memory, replacing: earlyConsole)

    #if SELFTEST_SECOND_OWNER
        // The one console node is claimed already, so the inventory must refuse a second owner:
        // the second-owner test requires the panic of a device the tree does not have.
        console = discoverConsole(in: &devices, mappingInto: &memory, replacing: console)
    #endif

    writeMemoryLine(tree.memory, to: &console)
    startInterrupts(in: &devices, mappingInto: &memory, timer: timerGrant, writingTo: &console)
    return console
}

/// Ends a boot that got as far as it can: prints the pass marker and powers the machine off. The
/// kernel built with `-D SELFTEST_PANIC` panics here instead.
///
/// - Context: Thread. Never returns.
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
/// Adopts the machine's memory, which lends its address space to the drivers that map registers.
private func adoptMemory(_ grant: consuming MemoryGrant, ram: Range<PhysicalAddress>?) -> KernelMemory {
    do {
        return try Machine.adoptMemory(grant, ram: ram)
    } catch {
        panic(error.reason)
    }
}

private func discoverConsole(
    in devices: inout DeviceInventory<DeviceTreeBlob>,
    mappingInto memory: inout KernelMemory,
    replacing earlyConsole: consuming Console
) -> Console {
    do {
        return try Console(discoveredIn: &devices, mappingInto: &memory, replacing: earlyConsole)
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

// MARK: - Interrupts and the tick

/// Has the timer tick, its interrupts served by the handler: takes the interrupt controller and
/// the timer's line from `devices`, enables the line, takes the timer with `timerGrant`, writes the
/// timer line, starts the timer, and hands the three to the interrupt handler, which unmasks
/// interrupts. Panics with what is missing or refused otherwise.
///
/// The timer's `compatible` name and the index of its interrupt are the CPU layer's facts, which
/// this carries to the inventory unread.
///
/// - Context: Early boot, with interrupts masked; they are unmasked when it returns.
private func startInterrupts(
    in devices: inout DeviceInventory<DeviceTreeBlob>,
    mappingInto memory: inout KernelMemory,
    timer timerGrant: consuming TimerGrant,
    writingTo console: inout Console
) {
    var controller = discoverInterruptController(in: &devices, mappingInto: &memory)
    let timerLine = discoverTimerLine(in: &devices)
    enable(timerLine, at: &controller)

    var timer = Timer(timerGrant)
    writeTimerLine(interrupt: timerLine.id, countsPerSecond: timer.countsPerSecond, to: &console)
    startTimer(&timer)

    InterruptPath.start(controller: controller, timer: timer, timerLine: timerLine)
}

/// Waits until the timer has ticked ``ticksBeforeEnd`` times, and writes a line for each tick, in
/// order.
///
/// It reads the handler's count and, while nothing new has arrived, waits for an interrupt. A tick
/// that arrives between the read and the wait is served at once; only its line waits for the next
/// interrupt.
///
/// - Important: Hangs when the timer never fires. The boot test's timeout catches that.
/// - Context: Thread.
private func waitForTicks(writingTo console: inout Console) {
    var ticksWritten: UInt64 = 0

    while ticksWritten < ticksBeforeEnd {
        if InterruptPath.tickCount > ticksWritten {
            ticksWritten += 1
            writeTickLine(ticksWritten, to: &console)
        } else {
            Machine.waitForInterrupt()
        }
    }
}

/// The interrupt controller claimed from `devices`; panics when the tree has none the kernel can
/// drive.
///
/// - Context: Early boot, with interrupts masked.
private func discoverInterruptController(
    in devices: inout DeviceInventory<DeviceTreeBlob>,
    mappingInto memory: inout KernelMemory
) -> InterruptController {
    do {
        return try InterruptController(discoveredIn: &devices, mappingInto: &memory)
    } catch {
        panic(error.reason)
    }
}

/// The timer's interrupt line, taken from its device tree node in `devices`; panics when the tree
/// has no such node or no such interrupt.
///
/// - Context: Early boot.
private func discoverTimerLine(in devices: inout DeviceInventory<DeviceTreeBlob>) -> InterruptLine {
    do {
        return try InterruptLine(
            discoveredIn: &devices,
            ofDeviceCompatibleWith: Timer.deviceTreeName,
            at: Timer.deviceTreeInterruptIndex
        )
    } catch {
        panic(error.reason)
    }
}

/// Has `controller` deliver `line`; panics when it cannot deliver the interrupt the device tree
/// named.
///
/// - Context: Early boot, with interrupts masked.
private func enable(_ line: borrowing InterruptLine, at controller: inout InterruptController) {
    do {
        try controller.enable(line)
    } catch {
        panic(error.reason)
    }
}

/// Starts `timer` at ``ticksPerSecond``; panics when its counter cannot tick that fast.
///
/// - Context: Early boot, with interrupts masked.
private func startTimer(_ timer: inout Timer) {
    do {
        try timer.start(ticksPerSecond: ticksPerSecond)
    } catch {
        panic(error.reason)
    }
}

/// Writes the timer line: the ID of the timer's interrupt, how fast its counter runs, and how
/// often it ticks.
///
/// - Context: Early boot.
private func writeTimerLine(interrupt: InterruptID, countsPerSecond: UInt64, to console: inout Console) {
    console.write(timerLineStart)
    console.write(decimal: interrupt.rawValue)
    console.write(", counter at ")
    console.write(decimal: countsPerSecond)
    console.write(" Hz, ticking at ")
    console.write(decimal: ticksPerSecond)
    console.write(" Hz\n")
}

/// Writes the line of tick number `tick`.
///
/// - Context: Thread.
private func writeTickLine(_ tick: UInt64, to console: inout Console) {
    console.write(tickLineStart)
    console.write(decimal: tick)
    console.write("\n")
}
