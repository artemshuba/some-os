import Arch
import Drivers
import Faulter
import Support
import someOS

/// The boot's proof that a typed domain the kernel has no thread stack for ends not started, and the
/// kernel goes on.
///
/// The kernel holds every free thread stack, and starts a domain, which gets no thread; then it
/// frees one, and starts another, which gets a thread but no stack for its own code; then, with
/// none free again, it supervises a third, whose supervisor gets no thread to watch from. Each ends
/// not started, with the reason, and once the kernel frees the stacks it held, every thread stack
/// and capability the three were given is back.
///
/// Only the stack-starvation self-test runs it: the stacks it makes stay mapped, so it leaves the
/// kernel no free page frames.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum StarvationDemonstration {
    /// A thread stack the demonstration holds, in a chain of them: an array cannot hold a value that
    /// cannot be copied.
    private final class HeldStack {
        /// The stack, until it is freed.
        var stack: ThreadStack?

        /// The stack held before this one.
        let next: HeldStack?

        init(_ stack: consuming ThreadStack, next: HeldStack?) {
            self.stack = .some(stack)
            self.next = next
        }
    }

    /// What the kernel holds that a domain takes a share of and must give back when it never starts.
    private struct Holdings: Equatable {
        let threadStacksInUse: Int
        let openSlotCount: Int

        /// What the kernel holds now.
        static var now: Holdings {
            Holdings(threadStacksInUse: KernelHeap.threadStacksInUse, openSlotCount: DomainRegistry.openSlotCount)
        }
    }

    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// The start of the line that says the three gave everything back.
    ///
    /// Part of the boot-test interface: the boot test requires `DOMAIN_STARVATION_LINE` in the
    /// Makefile.
    private static let summaryLineStart: StaticString = "domains without stacks: "

    private static let keptReason: StaticString = "typed domains that never started kept thread stacks or capabilities"
    private static let noStackHeldReason: StaticString = "no thread stack was free to hold"

    /// Starts the three without stacks, writes how each ended, and checks what came back.
    static func run(writingTo console: inout Drivers.Console) {
        let before = Holdings.now
        var held = holdEveryFreeStack(onto: nil)

        let threadless = TypedDomain(name: "threadless")
        threadless.start(Faulter.self, granting: makeGrant(for: threadless))
        TypedDomainDemonstration.writeEnding(of: threadless, to: &console)

        freeOne(of: &held)
        let stackless = TypedDomain(name: "stackless")
        stackless.start(Faulter.self, granting: makeGrant(for: stackless))
        TypedDomainDemonstration.writeEnding(of: stackless, to: &console)

        // The one freed came back when stackless's thread finished; it is held again.
        held = holdEveryFreeStack(onto: held)
        let unwatched = Supervisor(TypedDomain(name: "unwatched"))
        unwatched.start(Faulter.self, granting: makeGrant(for: unwatched.domain))
        unwatched.join()
        writeLastEnding(of: unwatched, to: &console)

        freeAll(held)

        guard Holdings.now == before else {
            panic(keptReason)
        }

        console.writeDiagnostic(summaryLineStart)
        console.write("ended not started, and every thread stack and capability came back\n")
    }

    /// A grant that fails at once, if the domain ever ran, with a sender held by `domain` whose
    /// receiver the kernel holds: a capability that must close when the domain ends unstarted.
    private static func makeGrant(for domain: TypedDomain) -> FaulterGrant {
        let channel = DomainServices.makeChannel(
            of: Int.self, capacity: 1, senderHeldBy: domain.holder, receiverHeldBy: .kernel)
        let receiver = channel.second
        _ = consume receiver
        return FaulterGrant(fault: .overflow, number: Int.max, peer: channel.first)
    }

    /// Takes thread stacks until none is free, chaining them onto `chain`; returns the last taken,
    /// or `chain` when none was free.
    private static func holdEveryFreeStack(onto chain: HeldStack?) -> HeldStack {
        var held = chain

        while true {
            do {
                held = HeldStack(try KernelHeap.makeThreadStack(), next: held)
            } catch {
                guard let held else {
                    panic(noStackHeldReason)
                }

                return held
            }
        }
    }

    /// Frees the first stack of `held`, and drops its link.
    private static func freeOne(of held: inout HeldStack) {
        let stack = held.stack.take()

        if let stack {
            KernelHeap.returnThreadStack(stack)
        }

        if let next = held.next {
            held = next
        }
    }

    /// Frees every stack still held in the chain from `held`.
    private static func freeAll(_ held: HeldStack) {
        var link: HeldStack? = held

        while let node = link {
            let stack = node.stack.take()

            if let stack {
                KernelHeap.returnThreadStack(stack)
            }

            link = node.next
        }
    }

    /// Writes how the last life of `supervisor`'s domain ended.
    private static func writeLastEnding(of supervisor: Supervisor, to console: inout Drivers.Console) {
        console.writeDiagnostic(lineStart)
        console.write(supervisor.domain.name)
        console.write(": ")
        supervisor.recentEndings.last?.write(to: &console)
        console.write("\n")
    }
}
