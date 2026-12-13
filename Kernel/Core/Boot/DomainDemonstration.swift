import Arch
import Drivers
import Support

/// The boot's proof that the kernel runs programs in boxes, and that a box reaches only what it was
/// handed.
///
/// One box at a time: the first box writes a line from EL0 through its console and exits; a C
/// program does the same, and another grows its heap until its budget refuses more, and one more
/// takes the last of its budget past a table line after refusals that changed nothing; a C program on
/// the C library prints a line longer than its console channel holds; a box changes the registers
/// it shares with the kernel and both keep their own (``SharedRegisterDemonstration``); a program
/// with a writable and executable segment is refused before it starts; four boxes fault, by writing
/// or running the kernel's pages, running their own stack and running an undefined instruction,
/// and the kernel goes on; the sandbox asks for what it was not given and
/// is refused each time; the spinner never calls and is stopped by its parent, which could only run
/// because the box gave way at every tick. Then two boxes at once (``TwinDemonstration``) and
/// hundreds in turn (``BoxTurnoverDemonstration``).
///
/// Each box's lines start with its name, then comes a line on how it ended; the boot test requires
/// them.
///
/// - Context: Thread, after `Scheduler.start()`.
enum DomainDemonstration {
    /// The start of every line about one box.
    ///
    /// Part of the boot-test interface: the boot test requires the `BOX_…_LINE`s in the Makefile.
    /// Change them with this text, the programs' lines and the endings' words (`DomainEnd`).
    static let lineStart: StaticString = "SwiftOS: box "

    /// How many ticks the spinner's parent sleeps before it stops the spinner.
    private static let spinnerTicks: UInt64 = 5

    /// Runs the demonstration and writes its lines.
    static func run(writingTo console: inout Console) {
        runToEnd("first", running: .first, withConsole: true, writingTo: &console)
        runToEnd("hello", running: .hello, withConsole: true, writingTo: &console)
        runToEnd("grower", running: .grower, withConsole: true, writingTo: &console)
        runToEnd("heapedge", running: .heapedge, withConsole: true, writingTo: &console)
        runToEnd("primes", running: .primes, withConsole: true, writingTo: &console)
        SharedRegisterDemonstration.run(writingTo: &console)
        runToEnd("writablecode", running: .writablecode, withConsole: false, writingTo: &console)
        runToEnd("intruder", running: .intruder, withConsole: false, writingTo: &console)
        runToEnd("hijacker", running: .hijacker, withConsole: false, writingTo: &console)
        runToEnd("stackrunner", running: .stackrunner, withConsole: false, writingTo: &console)
        runToEnd("undefined", running: .undefined, withConsole: false, writingTo: &console)
        runToEnd("sandbox", running: .sandbox, withConsole: true, writingTo: &console)
        stopSpinner(writingTo: &console)
        TwinDemonstration.run(writingTo: &console)
        BoxTurnoverDemonstration.run(writingTo: &console)
    }

    /// Joins `box` and writes how it ended.
    static func writeEnding(of box: HardwareDomain, to console: inout Console) {
        let ending = box.join()
        console.write(lineStart)
        console.write(box.name)
        console.write(": ")
        ending.write(to: &console)
        console.write("\n")
    }

    /// Runs `program` in a box named `name`, handed a console at handle 1 or nothing at all, writes
    /// what it writes, and how it ended.
    private static func runToEnd(
        _ name: StaticString,
        running program: BundledProgram,
        withConsole: Bool,
        writingTo console: inout Console
    ) {
        guard withConsole else {
            writeEnding(of: HardwareDomain.start(name, running: program, handing: []), to: &console)
            return
        }

        let channel = ConsoleChannel(name: name)
        let box = HardwareDomain.start(name, running: program, handing: [.console(channel)])
        channel.drain(into: &console, lineStart: lineStart)
        writeEnding(of: box, to: &console)
    }

    /// Starts the spinner, which never calls, sleeps, and stops it. The sleep ends only if the
    /// spinner gave way at a tick: the kernel is not preemptible, the box is.
    private static func stopSpinner(writingTo console: inout Console) {
        let spinner = HardwareDomain.start("spinner", running: .spinner, handing: [])
        Scheduler.sleep(ticks: spinnerTicks)
        spinner.stop()
        writeEnding(of: spinner, to: &console)
    }
}
