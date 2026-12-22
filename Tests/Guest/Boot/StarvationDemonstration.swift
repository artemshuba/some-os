import Arch
import Drivers
import Faulter
import Support
import someOS

/// The boot's proof that domains the kernel has no thread stack for end not started, and the kernel
/// goes on.
///
/// The kernel holds every free thread stack, and starts a domain, which gets no thread; then it
/// frees one, and starts another, which gets a thread but no stack for its own code; then, with
/// none free again, it supervises a third, whose supervisor gets no thread to watch from. Each ends
/// not started, with the reason, and once the kernel frees the stacks it held, every thread stack
/// and capability the three were given is back.
///
/// A separate boot with enough memory to back every slot refuses a foreground program and then
/// runs it in one returned slot. Both boots leave the stack pages mapped and end after this check.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum StarvationDemonstration {
    /// A thread stack the demonstration holds, in a chain of them: an array cannot hold a value that
    /// cannot be copied.
    private final class HeldStack {
        /// The stack, until it is freed.
        var stack: ThreadStack?

        /// The stack held before this one.
        var next: HeldStack?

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

    #if SELFTEST_STACK_STARVATION
        /// The most pages the copy of a program may take: the frames of one box.
        private static let stagedPageLimit = 64
    #endif

    /// Starts the three without stacks, writes how each ended, and checks what came back.
    static func run(writingTo console: inout Drivers.Console) {
        if readDeviceTree().bootArguments?.isString("test=launch-slots") == true {
            launchAtCapacity(writingTo: &console)
            return
        }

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

    /// Keep a second child running throughout refusal and recovery. The larger machine has enough
    /// memory for every stack and both boxes, so only a slot can be missing here.
    private static func launchAtCapacity(writingTo console: inout Drivers.Console) {
        let initial = Holdings.now
        let peerOutput = ConsoleChannel(name: "peer")
        let spinner = HardwareDomain.start("peer", running: .spinner, handing: [.console(peerOutput)])

        // Let the other core take the kernel lock even if the boot thread is the only one ready.
        Scheduler.sleep(ticks: 5)

        guard spinner.startTick != nil else {
            panic("peer did not start before launch refusal")
        }

        var held = holdEveryFreeStack(onto: nil)
        let full = KernelHoldings.now
        let identifiers = KernelHeap.boxIdentifiersInUse

        guard full.threadStacksInUse == ThreadStackRegion.maximumSlotCount else {
            panic("launch test ran out of frames before slots")
        }

        guard case .threadUnavailable(.noFreeThreadStackSlot) = launch(writingTo: &console) else {
            panic("box did not report thread slot exhaustion")
        }

        guard KernelHoldings.now == full, KernelHeap.boxIdentifiersInUse == identifiers else {
            panic("refused box kept resources")
        }

        #if SELFTEST_STACK_STARVATION
            refuseStagedLaunch()

            guard KernelHoldings.now.holdsTheSame(as: full) else {
                panic("refused box of a staged image kept resources")
            }
        #endif

        let interruptions = spinner.interruptionCount
        freeOne(of: &held)
        let beforeRetry = KernelHoldings.now

        guard case .exited(status: 0) = launch(writingTo: &console) else {
            panic("box failed after one slot returned")
        }

        guard KernelHoldings.now == beforeRetry, KernelHeap.boxIdentifiersInUse == identifiers else {
            panic("retried box kept resources")
        }

        Scheduler.sleep(ticks: 5)

        guard spinner.interruptionCount > interruptions else {
            panic("peer did not resume after launch refusal")
        }

        spinner.stop()

        guard case .stopped = spinner.join() else {
            panic("peer did not survive launch refusal")
        }

        freeAll(held)

        guard Holdings.now == initial else {
            panic("launch test kept stacks or slots")
        }

        console.writeDiagnostic("boxes: full stack region refused a launch, one returned slot sufficed, peer ran\n")
    }

    #if SELFTEST_STACK_STARVATION
        /// The pages of a staged image are back before the caller hears of the refusal, whoever still has the box.
        @inline(never)
        private static func refuseStagedLaunch() {
            let account = PageAccount(pageLimit: stagedPageLimit)
            let buffer = ImageStaging.copy(of: .first, paidBy: account)
            let byteCount = buffer.byteCount

            guard let image = try? StagedImage(buffer, byteCount: byteCount) else {
                panic("a whole buffer was refused as an image")
            }

            let child = HardwareDomain.start("staged", loading: .staged(image), handing: [])

            guard account.pagesInUse == 0 else {
                panic("a box refused a thread kept the pages of its image")
            }

            guard case .threadUnavailable(.noFreeThreadStackSlot) = child.join() else {
                panic("box of a staged image did not report thread slot exhaustion")
            }
        }
    #endif

    /// Use the foreground caller's order. A retained writer would block the drain.
    @inline(never)
    private static func launch(writingTo console: inout Drivers.Console) -> DomainEnd {
        let output = ConsoleChannel(name: "first")
        let child = HardwareDomain.start("first", running: .first, handing: [.console(output)])
        output.drain(into: &console, lineStart: nil)
        let ending = child.join()
        console.writeDiagnostic("launch: ")
        ending.write(to: &console)
        console.write("\n")
        return ending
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
            // Avoid recursively releasing up to 32,768 links when the caller lets go of the head.
            node.next = nil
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
