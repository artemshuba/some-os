import Drivers
import Greeter
import Support
import someOS

/// The boot's proof that the kernel runs Swift modules as typed domains, each in a heap of its own
/// and on a thread of its own.
///
/// greeter sums numbers in child tasks and writes its line through the console it was lent; then
/// the kernel says how it ended and whether everything it made stayed its own: its arena held at
/// least its numbers, it gave all of it back, and its jobs all ran on its thread, none left over.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum TypedDomainDemonstration {
    /// The start of every line about one typed domain.
    ///
    /// Part of the boot-test interface: the boot test requires the `DOMAIN_…_LINE`s in mk/boot-lines.mk.
    static let lineStart: StaticString = "domain "

    /// The bytes greeter's numbers take in its arena, without the block's header.
    private static let greeterNumberBytes = Greeter.numberCount * MemoryLayout<Int>.stride

    /// The jobs greeter runs at least: its first task's, and one per child task.
    private static let greeterMinimumJobs = 1 + Greeter.partCount

    /// Runs greeter, writes its lines, its ending, and what the kernel saw of its heap and jobs.
    static func run(writingTo console: inout Drivers.Console) {
        let channel = ConsoleChannel(name: Greeter.name)
        let greeter = TypedDomain(name: Greeter.name)
        let capability = DomainServices.mintConsole(writingTo: channel, heldBy: greeter.holder)
        greeter.start(Greeter.self, granting: capability)
        channel.drain(into: &console, lineStart: lineStart)
        writeEnding(of: greeter, to: &console)

        let keptOwn =
            greeter.peakArenaBytes >= greeterNumberBytes && greeter.arenaBytesAtEnd == 0
            && greeter.jobCount >= greeterMinimumJobs && greeter.droppedJobCount == 0
        console.writeDiagnostic(lineStart)
        console.write(greeter.name)
        console.write(
            keptOwn
                ? ": its objects lived in its own heap, all freed by its end, and its jobs ran on its own thread\n"
                : ": its heap or its jobs were not its own\n")
    }

    /// Joins `domain` and writes how it ended, as a line about it; for every demonstration of typed
    /// domains.
    static func writeEnding(of domain: TypedDomain, to console: inout Drivers.Console) {
        let ending = domain.join()
        console.writeDiagnostic(lineStart)
        console.write(domain.name)
        console.write(": ")
        ending.write(to: &console)
        console.write("\n")
    }
}
