import Clock
import Drivers
import Support
import someOS

/// The boot's proof that a device's driver can be a typed domain: the clock drives the machine's
/// real-time clock through capabilities over its registers and its interrupt line, and wakes at its
/// alarms with `await`.
///
/// The kernel starts it twice with the same grant, and checks between its lives: the first faults
/// while it waits for its line, and the kernel must take the line back disabled, with nobody
/// waiting, before the second gets it. The second wakes at the alarm the first left, then at its
/// own. After it, the line is at rest and every capability came back.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum ClockDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// Runs the clock's two lives over `device`, writes their lines and what the kernel saw of the
    /// line between and after them.
    static func run(over device: consuming DomainDevice, writingTo console: inout Drivers.Console) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let lineInterruptsBefore = InterruptPath.servedLineInterrupts
        let window = DeviceWindow(device.window)
        let line = DeviceLine(adopting: device.line)

        let channel = ConsoleChannel(name: Clock.name)
        let clock = TypedDomain(name: Clock.name)
        let grant = ClockGrant(
            console: DomainServices.mintConsole(writingTo: channel, heldBy: clock.holder),
            registers: DomainServices.mintRegisters(over: window, heldBy: clock.holder),
            interrupt: DomainServices.mintInterrupt(of: line, heldBy: clock.holder))

        clock.startRestartable(Clock.self, granting: grant)
        let firstFaulted = Self.isFault(clock.join())
        let restedBetween = line.isAtRest

        clock.restart()
        let secondFinished = Self.isFinish(clock.join())
        clock.dismiss()
        channel.drain(into: &console, lineStart: lineStart)

        writeLineStart(to: &console)
        console.write(
            firstFaulted && restedBetween
                ? "its first life faulted while it waited, and its line came back disabled with nobody waiting\n"
                : "its first life did not fault, or left its line enabled or waited on\n")

        // The clock's is the one adopted line, and the handler disables it at each interrupt: at most
        // one interrupt for each arming, however long the device holds its level.
        let interruptsPerArming = InterruptPath.servedLineInterrupts - lineInterruptsBefore <= line.armings
        let returned = line.isAtRest && DomainRegistry.openSlotCount == openSlotsBefore

        writeLineStart(to: &console)
        console.write(
            secondFinished && returned && interruptsPerArming
                ? "its second life finished, and its registers and line came back\n"
                : "its second life did not finish, kept its registers or line, or its line interrupted unarmed\n")
    }

    /// Whether `ending` is a fault in the domain's own code.
    private static func isFault(_ ending: DomainEnd) -> Bool {
        if case .faultedInCode = ending {
            return true
        }

        return false
    }

    /// Whether `ending` is the domain's first task returning.
    private static func isFinish(_ ending: DomainEnd) -> Bool {
        if case .finished = ending {
            return true
        }

        return false
    }

    /// Writes the start of a line about the clock, up to its name, a colon and a space.
    private static func writeLineStart(to console: inout Drivers.Console) {
        console.writeDiagnostic(lineStart)
        console.write(Clock.name)
        console.write(": ")
    }
}
