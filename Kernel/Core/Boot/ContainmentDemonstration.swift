import Drivers
import Faulter
import Support
import SwiftOS
import Watcher

/// The boot's proof that a typed domain's fault ends that domain alone.
///
/// Five domains fail at once, each in its own way: an overflow, an index out of range, a recursion
/// without end, a heap that runs out, and a recursion that calls the kernel at every level until
/// its stack is full, which the kernel's own stack must not feel. Each ends faulted, with what
/// happened and where, and the kernel goes on. A sixth, the watcher, waits on a channel whose only
/// sender the first holds, and its wait ends closed. Then 200 more fail in turn, and the kernel's free page frames, heap, thread
/// stacks and open capabilities are as they were before them, and the boot thread still runs no
/// task: no faulted domain's runtime state leaked into another thread.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum ContainmentDemonstration {
    /// What the kernel holds that a domain takes a share of.
    private struct Holdings: Equatable {
        let freePageCount: Int
        let heap: HeapStatistics
        let threadStacksInUse: Int
        let openSlotCount: Int

        /// What the kernel holds now.
        static var now: Holdings {
            Holdings(
                freePageCount: KernelHeap.freePageCount, heap: KernelHeap.statistics,
                threadStacksInUse: KernelHeap.threadStacksInUse, openSlotCount: DomainRegistry.openSlotCount)
        }
    }

    /// One way to fail, with the number that makes it happen and the name of the domain that shows
    /// it.
    private struct Failure {
        let name: StaticString
        let kind: FaultKind
        let number: Int
    }

    /// The five ways, in the order the boot shows them. The numbers: the largest `Int`, which
    /// overflows when doubled and recurses for ever; an index one past three elements; arrays of
    /// 1024 elements, 8 KiB each, which a 256 KiB arena runs out of.
    private static let failures = [
        Failure(name: "overflow", kind: .overflow, number: Int.max),
        Failure(name: "index", kind: .indexOutOfRange, number: 3),
        Failure(name: "recursion", kind: .recursion, number: Int.max),
        Failure(name: "hog", kind: .hoarding, number: 1024),
        Failure(name: "diver", kind: .diving, number: Int.max),
    ]

    /// How many domains fail in turn after the five.
    private static let turnoverCount = 200

    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// The start of the turnover's line.
    ///
    /// Part of the boot-test interface: the boot test requires `DOMAIN_TURNOVER_LINE` in the Makefile.
    private static let turnoverLineStart: StaticString = "SwiftOS: domains: "

    private static let keptReason: StaticString =
        "faulted typed domains kept page frames, heap, stacks or capabilities after they ended"
    private static let notFaultedReason: StaticString = "a typed domain meant to fault ended otherwise"
    private static let taskLeakedReason: StaticString = "a faulted typed domain's task is the boot thread's"

    /// Runs the five, the watcher and the turnover, and writes their lines.
    static func run(writingTo console: inout Drivers.Console) {
        showEachFailure(writingTo: &console)
        runTurnover(writingTo: &console)
    }

    /// Starts the watcher, then the five, each sharing nothing but the first's sender; writes how
    /// each ended, and the watcher's line.
    private static func showEachFailure(writingTo console: inout Drivers.Console) {
        let watcher = TypedDomain(name: Watcher.name)
        let watcherChannel = ConsoleChannel(name: Watcher.name)
        let domains = failures.map { TypedDomain(name: $0.name) }
        let peer = DomainServices.makeChannel(
            of: Int.self, capacity: 1, senderHeldBy: domains[0].holder, receiverHeldBy: watcher.holder)

        watcher.start(
            Watcher.self,
            granting: WatcherGrant(
                console: DomainServices.mintConsole(writingTo: watcherChannel, heldBy: watcher.holder),
                peer: peer.second))
        domains[0].start(
            Faulter.self, granting: FaulterGrant(fault: failures[0].kind, number: failures[0].number, peer: peer.first))

        for index in 1..<failures.count {
            domains[index].start(
                Faulter.self,
                granting: FaulterGrant(fault: failures[index].kind, number: failures[index].number, peer: nil))
        }

        watcherChannel.drain(into: &console, lineStart: lineStart)

        for domain in domains + [watcher] {
            TypedDomainDemonstration.writeEnding(of: domain, to: &console)
        }
    }

    /// Runs ``turnoverCount`` faulters one after another, cycling the five ways, and checks that the
    /// kernel holds what it held before them.
    private static func runTurnover(writingTo console: inout Drivers.Console) {
        // A first round lets the heap take the regions every domain needs, which it keeps.
        for failure in failures {
            runOneFaulter(failure)
        }

        let before = Holdings.now

        for round in 0..<turnoverCount {
            runOneFaulter(failures[round % failures.count])
        }

        guard Holdings.now == before else {
            panic(keptReason)
        }

        guard OwnCode.runningThreadSeesNoTask else {
            panic(taskLeakedReason)
        }

        console.write(turnoverLineStart)
        console.write(decimal: turnoverCount)
        console.write(
            " faulted in turn; every page frame, heap byte, thread stack and capability came back, and no task leaked into another thread\n"
        )
    }

    /// Runs one faulter that fails as `failure` says, and waits for it to end faulted.
    private static func runOneFaulter(_ failure: Failure) {
        let domain = TypedDomain(name: failure.name)
        domain.start(Faulter.self, granting: FaulterGrant(fault: failure.kind, number: failure.number, peer: nil))

        guard case .faultedInCode = domain.join() else {
            panic(notFaultedReason)
        }
    }
}
