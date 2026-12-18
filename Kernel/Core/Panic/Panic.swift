import Arch
import Drivers
import Support
import Synchronization

/// The text between the system name and the panic reason.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` classifies a run as a panic when its
/// `PANIC_PREFIX` (the system prefix and this text) appears anywhere in the serial output.
private let panicPrefix: StaticString = "PANIC: "

/// The line a panic prints before its own when another core did not stop in time: it may then
/// have printed into the panic's line.
///
/// Part of the boot-test interface: mk/boot-lines.mk's `CORES_NOT_STOPPED_LINE`, which the panic tests
/// require to be absent. Change both together.
private let coresNotStoppedLine: StaticString = "a core did not stop before the panic\n"

/// Whether a core has begun to panic: the first to set it prints, and every later one halts in
/// silence.
private let panicking = Atomic<Bool>(false)

/// Stops the kernel: prints what was violated and where, then powers the machine off.
///
/// After the system name it prints `PANIC: <reason> (<file>:<line>)`, on a
/// second owner of the console, so it works whoever holds the console and whether or not it was
/// opened: the early console's port until the device tree has given the console's registers, the
/// discovered console's after. If the machine does not power off, it halts.
///
/// A line break goes out before the prefix. A panic can stop the kernel in the middle of a line,
/// so without it the reason and `file:line` would trail whatever was half-printed; with it they
/// always start a line of their own. A panic that came at the start of a line gets an empty line
/// before it, which is harmless.
///
/// It masks interrupts first, and stops every other core (``stopOtherCores()``): taking the
/// console over is valid only while nothing else can run. The code that holds the second owner
/// ends in the power-off, and the compiler requires that it never returns.
///
/// - Context: Any. Never returns.
public func panic(_ reason: StaticString, file: StaticString = #fileID, line: UInt = #line) -> Never {
    Machine.maskInterrupts()
    ExceptionContext.enter()
    let othersStopped = stopOtherCores()

    EarlyConsole.stealForPanic { port in
        var console = port

        if !othersStopped {
            console.writeDiagnostic(coresNotStoppedLine)
        }

        console.write("\n")
        console.writeDiagnostic(panicPrefix)
        console.write(reason)
        console.write(" (")
        console.write(file)
        console.write(":")
        console.write(decimal: line)
        console.write(")\n")

        Machine.powerOff()
    }
}

/// Stops the kernel on a fault the CPU reported: prints what happened and where, then powers the
/// machine off.
///
/// After the system name it prints `PANIC: <reason>: [address 0x…, ][vector <n>, ]pc 0x…, syndrome
/// 0x…`, on a second owner of the console, after a line break, for the same reasons as the other
/// `panic`. A fault line has no `file:line`: the CPU knows the address of the instruction, and
/// `llvm-symbolizer --obj=<kernel.elf> <pc>` turns it into a source line. It masks interrupts
/// and stops the other cores first, for the same reason as the other `panic`.
///
/// - Context: Any. Never returns.
func panic(_ fault: Fault) -> Never {
    Machine.maskInterrupts()
    ExceptionContext.enter()
    let othersStopped = stopOtherCores()

    EarlyConsole.stealForPanic { port in
        var console = port

        if !othersStopped {
            console.writeDiagnostic(coresNotStoppedLine)
        }

        console.write("\n")
        console.writeDiagnostic(panicPrefix)
        console.write(fault.reason)
        fault.writeDetails(to: &console)
        console.write("\n")

        Machine.powerOff()
    }
}

/// What a core does each time round a wait for a lock: halts when another core has begun to panic,
/// as that core asks every other to, for a waiter with interrupts masked, which its signal cannot
/// reach; and otherwise tells the CPU it spins (``Arch/Machine/pauseWhileSpinning()``).
///
/// - Context: Any.
func pauseOrHaltForPanic() {
    guard panicking.load(ordering: .acquiring) else {
        Machine.pauseWhileSpinning()
        return
    }

    InterruptPath.noteThisCoreStopped()
    Machine.halt()
}

/// Makes the calling core the one that panics, and stops every other; returns whether they all
/// stopped in time. A core that finds another panicking already halts here instead, in silence:
/// one panic line is printed, the first.
///
/// - Context: Any, with interrupts masked.
private func stopOtherCores() -> Bool {
    guard !panicking.exchange(true, ordering: .acquiringAndReleasing) else {
        InterruptPath.noteThisCoreStopped()
        Machine.halt()
    }

    return InterruptPath.stopOtherCores()
}
