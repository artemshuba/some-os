import Arch
import Drivers
import Support

/// The start of the line `panic` prints, before the reason.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` classifies a run as a panic when this
/// text appears anywhere in the serial output, its `PANIC_PREFIX`. Change both together.
private let panicPrefix: StaticString = "SwiftOS: PANIC: "

/// Stops the kernel: prints what was violated and where, then powers the machine off.
///
/// The one panic entry point. It prints one line, `SwiftOS: PANIC: <reason> (<file>:<line>)`, on a
/// second owner of the console, so it works whoever holds the console and whether or not it was
/// opened: the early console's port until the device tree has given the console's registers, the
/// discovered console's after. If the machine does not power off, it halts.
///
/// A line break goes out before the prefix. A panic can stop the kernel in the middle of a line,
/// so without it the reason and `file:line` would trail whatever was half-printed; with it they
/// always start a line of their own. A panic that came at the start of a line gets an empty line
/// before it, which is harmless.
///
/// It masks interrupts first: taking the console over is valid only while nothing else can run,
/// and with one CPU, an interrupt handler is the only other code that could. The code that holds
/// the second owner ends in the power-off, and the compiler requires that it never returns.
///
/// - Context: Any. Never returns.
public func panic(_ reason: StaticString, file: StaticString = #fileID, line: UInt = #line) -> Never {
    Machine.maskInterrupts()
    ExceptionContext.enter()

    EarlyConsole.stealForPanic { port in
        var console = port

        console.write("\n")
        console.write(panicPrefix)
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
/// It prints one line, `SwiftOS: PANIC: <reason>: [address 0x…, ][vector <n>, ]pc 0x…, syndrome
/// 0x…`, on a second owner of the console, after a line break, for the same reasons as the other
/// `panic`. A fault line has no `file:line`: the CPU knows the address of the instruction, and
/// `llvm-symbolizer --obj=<kernel.elf> <pc>` turns it into a source line. It masks interrupts
/// first, for the same reason as the other `panic`.
///
/// - Context: Any. Never returns.
func panic(_ fault: Fault) -> Never {
    Machine.maskInterrupts()
    ExceptionContext.enter()

    EarlyConsole.stealForPanic { port in
        var console = port

        console.write("\n")
        console.write(panicPrefix)
        console.write(fault.reason)
        fault.writeDetails(to: &console)
        console.write("\n")

        Machine.powerOff()
    }
}
