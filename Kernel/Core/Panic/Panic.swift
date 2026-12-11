import Arch
import Drivers
import Support

/// The start of the line `panic` prints, before the reason.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` classifies a run as a panic when a
/// line starts with this text, its `PANIC_PREFIX`. Change both together.
private let panicPrefix: StaticString = "SwiftOS: PANIC: "

/// Stops the kernel: prints what was violated and where, then powers the machine off.
///
/// The one panic entry point. It prints one line, `SwiftOS: PANIC: <reason> (<file>:<line>)`, on a
/// second owner of the early console, so it works whoever holds the console and whether or not it
/// was opened. If the machine does not power off, it halts.
///
/// - Important: Taking the console over is valid only while the kernel runs one CPU with
///   interrupts masked, as it does throughout early boot. Once interrupts are unmasked, this
///   function must mask them before it takes the console.
/// - Context: Any. Never returns.
public func panic(_ reason: StaticString, file: StaticString = #fileID, line: UInt = #line) -> Never {
    var console = EarlyConsole.stealForPanic()

    console.write(panicPrefix)
    console.write(reason)
    console.write(" (")
    console.write(file)
    console.write(":")
    console.write(decimal: line)
    console.write(")\n")

    Machine.powerOff()
}
