import Arch
import Drivers
import Support

/// The boot's proof that boxes run at once, each in its own address space: two boxes run the same
/// program at the same addresses, each keeping a word of its own on its stack through rounds in
/// which the other runs.
///
/// Each twin writes a line per round and exits with 0 only if its word never changed. Then one line
/// says whether their runs overlapped, each interrupted while the other went on; and, when more
/// than one core runs, another says whether a tick found both running at EL0 at once, on two
/// cores, as boxes run without the kernel lock.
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

    /// The lines about the twins on two cores.
    ///
    /// Part of the boot-test interface: the boot test requires `BOX_TWINS_AT_ONCE_LINE` in the
    /// Makefile when more than one core runs.
    private static let atOnceLine: StaticString =
        "SwiftOS: boxes left and right: ran their code at once, on two cores\n"
    private static let atOnceMissedLine: StaticString =
        "SwiftOS: boxes left and right: never seen running their code at once\n"

    /// Runs both twins, writes their lines, how each ended, and whether they ran interleaved; and,
    /// when `coreCount` is more than one, whether they ran at once.
    static func run(onCores coreCount: Int, writingTo console: inout Console) {
        InterruptPath.forgetDomainsSeenAtOnce()
        let leftChannel = ConsoleChannel(name: "left")
        let rightChannel = ConsoleChannel(name: "right", sharingReadinessWith: leftChannel)
        let left = HardwareDomain.start("left", running: .twin, argument: leftWord, handing: [.console(leftChannel)])
        let right = HardwareDomain.start(
            "right", running: .twin, argument: rightWord, handing: [.console(rightChannel)])

        ConsoleChannel.drain([leftChannel, rightChannel], into: &console, lineStart: DomainDemonstration.lineStart)
        DomainDemonstration.writeEnding(of: left, to: &console)
        DomainDemonstration.writeEnding(of: right, to: &console)

        console.write(lineStart)

        if ranInterleaved(left, right) {
            console.write("ran interleaved, each keeping its own word at the same address\n")
        } else {
            console.write("did not run interleaved\n")
        }

        if coreCount > 1 {
            console.write(ranAtOnce(left, right) ? atOnceLine : atOnceMissedLine)
        }
    }

    /// Whether the last pair of domains a tick found running at once is the two ended boxes, in
    /// either order: the record names no other domain, as none runs meanwhile.
    private static func ranAtOnce(_ first: HardwareDomain, _ second: HardwareDomain) -> Bool {
        guard let firstWord = OwnCode.holderWord(of: first.holder),
            let secondWord = OwnCode.holderWord(of: second.holder),
            let (interrupted, other) = InterruptPath.domainsSeenAtOnce
        else {
            return false
        }

        return (interrupted, other) == (firstWord, secondWord) || (interrupted, other) == (secondWord, firstWord)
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
