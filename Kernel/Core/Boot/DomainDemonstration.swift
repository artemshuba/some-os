import Arch
import Drivers
import Support

/// The boot's proof that the kernel runs programs in boxes: the first box writes a line from EL0
/// through its console capability and exits.
///
/// It writes the box's lines, then how the box ended, after the tasks' lines; the boot test requires
/// both.
///
/// - Context: Thread, after `Scheduler.start()`.
enum DomainDemonstration {
    /// The start of every line about a box.
    ///
    /// Part of the boot-test interface: the boot test requires `BOX_HELLO_LINE` and `BOX_EXIT_LINE`
    /// in the Makefile. Change them with this text.
    private static let lineStart: StaticString = "SwiftOS: box "

    /// Runs the demonstration and writes its lines.
    static func run(writingTo console: inout Console) {
        let channel = ConsoleChannel(name: "first")
        let box = HardwareDomain.start("first", running: .first, handing: [.console(channel)])
        channel.drain(into: &console, lineStart: lineStart)
        writeEnding(of: box, to: &console)
    }

    /// Joins `box` and writes how it ended.
    private static func writeEnding(of box: HardwareDomain, to console: inout Console) {
        let ending = box.join()
        console.write(lineStart)
        console.write(box.name)
        console.write(": ")
        ending.write(to: &console)
        console.write("\n")
    }
}
