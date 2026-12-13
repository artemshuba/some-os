import Arch
import Drivers
import Support

/// The boot's proof that boxes run at once, each in its own address space: two boxes run the same
/// program at the same addresses, each keeping a word of its own on its stack through rounds in
/// which the other runs.
///
/// Each twin writes a line per round and exits with 0 only if its word never changed. Then one line
/// says whether their runs overlapped, each interrupted while the other went on.
///
/// - Context: Thread, after `Scheduler.start()`.
enum TwinDemonstration {
    /// The start of the line about both twins.
    ///
    /// Part of the boot-test interface: the boot test requires `BOX_TWINS_LINE` in the Makefile.
    private static let lineStart: StaticString = "SwiftOS: boxes left and right: "

    /// The words the twins start with and keep: "LEFT" and "RIGHT" in ASCII, so a word that moved
    /// from one box to the other is easy to tell in a memory dump.
    private static let leftWord: UInt64 = 0x4c45_4654
    private static let rightWord: UInt64 = 0x52_4947_4854

    /// Runs both twins, writes their lines, how each ended, and whether they ran interleaved.
    static func run(writingTo console: inout Console) {
        let leftChannel = ConsoleChannel(name: "left")
        let rightChannel = ConsoleChannel(name: "right")
        let left = HardwareDomain.start("left", running: .twin, argument: leftWord, handing: [.console(leftChannel)])
        let right = HardwareDomain.start(
            "right", running: .twin, argument: rightWord, handing: [.console(rightChannel)])

        leftChannel.drain(into: &console, lineStart: DomainDemonstration.lineStart)
        rightChannel.drain(into: &console, lineStart: DomainDemonstration.lineStart)
        DomainDemonstration.writeEnding(of: left, to: &console)
        DomainDemonstration.writeEnding(of: right, to: &console)

        console.write(lineStart)

        if ranInterleaved(left, right) {
            console.write("ran interleaved, each keeping its own word at the same address\n")
        } else {
            console.write("did not run interleaved\n")
        }
    }

    /// Whether each of the two ended boxes started before the other ended, and was interrupted
    /// while it ran: so the CPU went from one to the other and back.
    private static func ranInterleaved(_ first: HardwareDomain, _ second: HardwareDomain) -> Bool {
        guard let firstStart = first.startTick, let firstEnd = first.endTick,
            let secondStart = second.startTick, let secondEnd = second.endTick
        else {
            return false
        }

        return firstStart < secondEnd && secondStart < firstEnd && first.interruptionCount > 0
            && second.interruptionCount > 0
    }
}
