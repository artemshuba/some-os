import Drivers
import Sleeper
import Support
import someOS

/// The boot's proof that a typed domain waits for moments on a clock it was granted, and that a clock
/// keeps no wait that has ended.
///
/// First tasks of the kernel wait on a clock whose time the kernel sets (``SetClockChecks``), where
/// each moment comes exactly when it is told to. Then sleeper waits on the machine's counter in two
/// lives with one grant: the first faults while it waits for a deadline, and the clock must have
/// forgotten the wait before the second starts; the second makes its checks and finishes with two
/// tasks waiting, which the clock must forget too.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum DeadlineDemonstration {
    /// The start of every line about sleeper, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// Runs the checks and the two lives, and writes their lines and what the kernel saw.
    ///
    /// Part of the boot-test interface: the boot test requires `CLOCK_SET_LINE` and the
    /// `DOMAIN_SLEEPER_…_LINE`s in mk/boot-lines.mk.
    static func run(writingTo console: inout Drivers.Console) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let failure = SetClockChecks.run()
        console.writeDiagnostic("clocks: ")
        console.write(failure ?? "every wait ended once, at its moment or before it, and none was left")
        console.write("\n")

        runSleeper(openSlotsBefore: openSlotsBefore, writingTo: &console)
    }

    /// Runs sleeper's two lives; `openSlotsBefore` slots were open before the demonstration.
    private static func runSleeper(openSlotsBefore: Int, writingTo console: inout Drivers.Console) {
        let lives = SleeperLives()
        let sleeper = lives.domain

        sleeper.startRestartable(Sleeper.self, granting: lives.grant(faults: [true, false]))
        let hasFaulted = sleeper.join().isFaultInCode
        let forgotFirst = lives.clock.waitCount == 0 && sleeper.lateJobCount == 0

        sleeper.restart()
        let hasFinished = sleeper.join().isFinish
        let forgotSecond = lives.clock.waitCount == 0 && sleeper.lateJobCount == 0
        sleeper.dismiss()
        lives.channel.drain(into: &console, lineStart: lineStart)

        writeLineStart(to: &console)
        console.write(
            hasFaulted && forgotFirst
                ? "its first life faulted while it waited for a deadline, and its clock forgot the wait\n"
                : "its first life did not fault, or its clock kept the wait\n")

        let returned =
            forgotSecond && DomainRegistry.clocksWaitedOn.isEmpty && DomainRegistry.openSlotCount == openSlotsBefore
        writeLineStart(to: &console)
        console.write(
            hasFinished && returned
                ? "its second life finished on the same clock, which forgot the two tasks it left waiting\n"
                : "its second life did not finish, or left a wait or a capability\n")
    }

    /// Writes the start of a line about sleeper, up to its name, a colon and a space.
    private static func writeLineStart(to console: inout Drivers.Console) {
        console.writeDiagnostic(lineStart)
        console.write(Sleeper.name)
        console.write(": ")
    }
}
