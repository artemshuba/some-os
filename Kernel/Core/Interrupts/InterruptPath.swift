import Arch
import Drivers
import Support
import Synchronization

/// Called by the bottom layer each time the CPU takes an interrupt; returns whether to preempt the
/// interrupted code.
///
/// The bottom layer saves every register of the interrupted code before the call and restores them
/// after it returns, so this is an ordinary Swift function. It serves one interrupt; if another is
/// pending, the CPU takes it again as soon as the interrupted code runs.
///
/// A tick, or an interrupt of a line a driver domain waits on, preempts a typed domain's own code
/// (``OwnCode/isPreemptible``): the bottom layer then returns to `kernelPreempted`, in thread
/// context, before the interrupted code, and the switch there delivers the line's interrupt.
/// Nothing else is ever preempted, so kernel code still runs until it gives the CPU away.
///
/// - Context: Interrupt, with interrupts masked, on the interrupted code's stack. Returns.
@c(kernelInterrupt)
public func kernelInterrupt() -> Bool {
    ExceptionContext.enter()

    #if SELFTEST_EXCEPTION_MIGRATION
        ExceptionMigration.onInterrupt()
    #endif

    let served = InterruptPath.handle()
    ExceptionContext.leave()
    return served != .other && OwnCode.isPreemptible
}

/// What the interrupt handlers own, and what they tell the rest of the kernel.
///
/// Thread context hands the interrupt controller, the timer and the timer's line to the handlers
/// once, in ``start(controller:timer:timerLine:)``, and holds none of them after. Every core's
/// handler serves its interrupts with the same three: the controller's CPU interface and private
/// lines, and the timer, are each core's own behind the same addresses and registers, so a core's
/// handler only borrows them and acts on its own. What the handlers tell thread context is how
/// many ticks each core's timer has delivered, which thread context only reads, and which two
/// domains a tick last found running their code at once on two cores, typed domains' own code or
/// boxes (``domainsSeenAtOnce``).
///
/// Cores signal each other through the same controller: ``wake(_:)`` gets an idle core out of its
/// wait, as the scheduler has a thread for it, and ``stopOtherCores()`` halts every other core for
/// a panic.
///
/// A device's shared line is adopted for a driver domain in thread context (``adopt(_:)``): routed
/// to the boot core, and disabled except while its driver waits. When it interrupts, the handler
/// disables it and records it as pending; thread context takes the pending lines at its next
/// switch (``takePendingLines()``) and wakes their waiters, which the handler never touches.
///
/// A handler allocates nothing, takes no lock, loops only over the cores and prints nothing. Its ways out other
/// than returning are `panic`, on an interrupt nothing enabled, and a halt, on the stop signal.
enum InterruptPath {
    /// How many ticks the boot core's timer has delivered since the path started: the kernel's
    /// time.
    ///
    /// - Context: Thread.
    static var tickCount: UInt64 {
        // Valid by the discipline on `devices`: a read, after its one write or before it.
        unsafe devices?.time ?? 0
    }

    /// The handlers' devices; nil until the path has started.
    ///
    /// The one variable the compiler cannot see is safe, exempted by hand. Its discipline:
    ///
    /// - it is written once, by ``start(controller:timer:timerLine:)``, in thread context on the
    ///   boot core with interrupts masked, before they are first unmasked on any core and before
    ///   any other core starts, which sees the write (`Machine.startCore` orders it before);
    /// - after that it is only read: every access borrows it, from any core's handler or thread
    ///   context, and reads never conflict. What changes behind it is each core's own hardware and
    ///   its own atomic counter.
    ///
    /// Each use says which half makes it valid.
    nonisolated(unsafe) private static var devices: Devices? = nil

    #if SELFTEST_INTERRUPT_ALLOCATION
        /// Every tick the handler served, kept in a growing array, so the handler allocates: the
        /// interrupt-allocation test requires the heap's panic in exception context.
        ///
        /// Valid as no other access is: the first append panics before it changes the array.
        nonisolated(unsafe) private static var history: [UInt64] = []
    #endif

    /// Why the handler stops the kernel when an interrupt arrives before the path has its devices.
    /// Nothing unmasks interrupts before that, so it means the kernel's own wiring is wrong; were
    /// the handler to return, the interrupt would stay pending and be taken again at once, for
    /// ever.
    private static let notStartedReason: StaticString = "an interrupt arrived before the interrupt path started"

    /// Why the path cannot start: a signal number the controller does not have.
    private static let noSignalReason: StaticString = "the interrupt controller has no signal between cores"

    /// The signal numbers the kernel uses: 0 to wake an idle core, 1 to stop a core for a panic.
    private static let wakeSignalNumber: UInt32 = 0
    private static let stopSignalNumber: UInt32 = 1

    /// How long a panic waits for the other cores to stop, in parts of a second: a hundredth, a
    /// tick, far longer than a signal takes to arrive.
    private static let stopWaitDivisor: UInt64 = 100

    /// The record of a core that runs no domain's code.
    private static let noDomainCode: UInt64 = 0

    /// Why a line cannot be adopted: it is not a shared one the pending set has a bit for, or the
    /// controller refused it.
    private static let undeliverableLineReason: StaticString = "a line adopted for a domain cannot be delivered"

    /// How many ticks `core`'s timer has delivered since the core joined the path; zero before.
    ///
    /// - Context: Thread.
    static func tickCount(of core: CoreIndex) -> UInt64 {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.tickCount(of: core) ?? 0
    }

    /// Hands the devices to the interrupt handlers and lets the boot core take interrupts. The
    /// calling core keeps the kernel's time.
    ///
    /// The devices are in place before interrupts are unmasked, so an interrupt already pending,
    /// taken at once, finds them.
    ///
    /// - Context: Early boot, on the boot core, with interrupts masked. Called once, before any
    ///   other core starts.
    static func start(
        controller: consuming InterruptController,
        timer: consuming Timer,
        timerLine: consuming InterruptLine
    ) {
        guard let wakeSignal = CoreSignal(number: wakeSignalNumber),
            let stopSignal = CoreSignal(number: stopSignalNumber)
        else {
            panic(noSignalReason)
        }

        let core = Machine.coreIndex

        // Valid by the first half of the discipline on `devices`: this is the one write, and
        // interrupts are still masked.
        unsafe devices = Devices(
            controller: controller,
            timer: timer,
            timerLine: timerLine,
            timekeeper: core,
            ticks: PerCore { _ in Atomic(0) },
            wakeSignal: wakeSignal,
            stopSignal: stopSignal,
            targets: PerCore { _ in Atomic(0) },
            stopped: Atomic(0),
            domainCode: PerCore { _ in Atomic(0) },
            domainCodeAtOnce: Atomic(0),
            waitingForInterrupt: PerCore { _ in Atomic(false) },
            adoptedLines: Atomic(0),
            pendingLines: Atomic(0),
            lineInterrupts: Atomic(0)
        )

        // Valid by the second half of the discipline: a read. The controller is on, and the boot
        // core's timer line was enabled with it.
        unsafe devices?.enableSignals(on: core)
        Machine.unmaskInterrupts()
    }

    /// Turns on the calling core's half of the devices and lets it take interrupts: the start of
    /// every core but the boot core.
    ///
    /// - Context: A core's start, with interrupts masked, after ``start(controller:timer:timerLine:)``.
    static func startThisCore() {
        do {
            // Valid by the second half of the discipline on `devices`: a read.
            guard try unsafe devices?.startThisCore(Machine.coreIndex) != nil else {
                panic(notStartedReason)
            }
        } catch {
            panic(error.reason)
        }

        Machine.unmaskInterrupts()
    }

    /// The holder words of the last two domains a tick found running their code at once, on two
    /// cores, or nil when no tick has since ``forgetDomainsSeenAtOnce()``.
    ///
    /// - Context: Thread.
    static var domainsSeenAtOnce: (UInt64, UInt64)? {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.domainsSeenAtOnce
    }

    /// Forgets the domains ticks have found running at once.
    ///
    /// - Context: Thread.
    static func forgetDomainsSeenAtOnce() {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.domainCodeAtOnce.store(0, ordering: .relaxed)
    }

    /// Records that the calling core runs the code of the domain whose holder word is `holder`
    /// from now, a typed domain's own code or a box, or none for zero. Before the path starts it
    /// records nothing.
    ///
    /// - Context: Thread, just after giving up the kernel lock for that code or before waiting
    ///   to take it back. Only the calling core writes its own record.
    static func noteDomainCode(of holder: UInt64) {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.domainCode[Machine.coreIndex.rawValue].store(holder, ordering: .relaxed)
    }

    /// Records that the calling core runs no domain's code from now.
    ///
    /// - Context: Thread, before waiting for the kernel lock.
    static func noteKernelCode() {
        noteDomainCode(of: noDomainCode)
    }

    /// Records whether the calling core waits for an interrupt from now. Before the path starts
    /// it records nothing.
    ///
    /// - Context: Thread, with interrupts masked: around the idle core's wait.
    static func noteWaitingForInterrupt(_ waiting: Bool) {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.waitingForInterrupt[Machine.coreIndex.rawValue].store(waiting, ordering: .releasing)
    }

    /// Whether `core` waits for an interrupt now: it gave the kernel lock up to wait, and nothing
    /// has ended the wait yet.
    ///
    /// - Context: Thread.
    static func isWaitingForInterrupt(_ core: CoreIndex) -> Bool {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.waitingForInterrupt[core.rawValue].load(ordering: .acquiring) ?? false
    }

    /// Gets `core` out of its wait for an interrupt, when it has joined the path.
    ///
    /// - Context: Thread.
    static func wake(_ core: CoreIndex) {
        // Valid by the discipline on `devices`: a read.
        guard let signal = unsafe devices?.wakeSignal else {
            return
        }

        _ = unsafe devices?.send(signal, to: core.bit, from: Machine.coreIndex)
    }

    /// Halts every other core that has joined the path, and waits a while for them to say so;
    /// returns whether every one did. Before the path has started no other core runs, and it
    /// returns true at once.
    ///
    /// - Context: Any, with interrupts masked: a panic's.
    static func stopOtherCores() -> Bool {
        // Valid by the discipline on `devices`: a read.
        guard let signal = unsafe devices?.stopSignal,
            let sentTo = unsafe devices?.send(signal, to: UInt8.max, from: Machine.coreIndex)
        else {
            return true
        }

        let start = Machine.readCounter()
        let limit = Machine.counterFrequency / stopWaitDivisor

        while Machine.readCounter() &- start < limit {
            // Valid by the discipline on `devices`: a read.
            let stopped = unsafe devices?.stopped.load(ordering: .acquiring) ?? 0

            if stopped & sentTo == sentTo {
                return true
            }

            // Under QEMU's single-threaded TCG the cores asked to stop need this core's time.
            Machine.pauseWhileSpinning()
        }

        return false
    }

    /// Records that the calling core halts of its own accord, for another core's panic: the
    /// panicking core then waits for it no longer.
    ///
    /// - Context: Any.
    static func noteThisCoreStopped() {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.stopped.bitwiseOr(Machine.coreIndex.bit, ordering: .releasing)
    }

    // MARK: - Lines for driver domains

    /// Adopts the shared `line` for a driver domain: routes it to the boot core, disabled, with its
    /// trigger, and then lets the handler serve it. Panics when the path has not started, or the
    /// line is not a shared one below the limit of the pending set.
    ///
    /// - Context: Thread, under the kernel lock, once per line.
    static func adopt(_ line: borrowing InterruptLine) {
        // Valid by the discipline on `devices`: reads. The controller's writes are its own.
        guard let bit = Devices.lineBit(of: line.id), let timekeeper = unsafe devices?.timekeeper,
            let targets = unsafe devices?.targets[timekeeper.rawValue].load(ordering: .acquiring)
        else {
            panic(undeliverableLineReason)
        }

        do {
            // Valid for the same reason.
            try unsafe devices?.configureShared(line, targets: targets)
        } catch {
            panic(undeliverableLineReason)
        }

        // Valid for the same reason. Set after the routing, so the handler never serves a line
        // still being routed.
        unsafe devices?.adoptedLines.bitwiseOr(bit, ordering: .releasing)
    }

    /// Enables the adopted `line`: its next interrupt reaches the handler.
    ///
    /// - Context: Thread.
    static func enable(_ line: borrowing InterruptLine) {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.enableShared(line)
    }

    /// Disables the adopted `line`.
    ///
    /// - Context: Thread.
    static func disable(_ line: borrowing InterruptLine) {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.disableShared(line)
    }

    /// Whether the adopted `line` is enabled at the controller.
    ///
    /// - Context: Thread.
    static func isEnabled(_ line: borrowing InterruptLine) -> Bool {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.isEnabled(line) ?? false
    }

    /// The bit of the adopted `line` in the set ``takePendingLines()`` returns.
    ///
    /// - Context: Any.
    static func pendingBit(of line: borrowing InterruptLine) -> UInt64 {
        Devices.lineBit(of: line.id) ?? 0
    }

    /// How many interrupts of adopted lines the handler has served, on every core; zero before the
    /// path starts.
    ///
    /// - Context: Thread.
    static var servedLineInterrupts: UInt64 {
        // Valid by the discipline on `devices`: a read.
        unsafe devices?.lineInterrupts.load(ordering: .acquiring) ?? 0
    }

    /// Takes the adopted lines that have interrupted since the last call, one bit each, leaving none.
    ///
    /// - Context: Thread.
    static func takePendingLines() -> UInt64 {
        // Valid by the discipline on `devices`: a read. Acquiring, so the handler's disabling of each
        // line is seen.
        unsafe devices?.pendingLines.exchange(0, ordering: .acquiring) ?? 0
    }

    // MARK: - Serving

    /// Serves one interrupt on the calling core; returns what it served.
    ///
    /// File-private, so that only ``kernelInterrupt()`` calls it, and so only the CPU taking an
    /// interrupt.
    ///
    /// - Context: Interrupt.
    fileprivate static func handle() -> ServedInterrupt {
        let core = Machine.coreIndex

        // Valid by the second half of the discipline on `devices`: a read.
        guard let served = unsafe devices?.serve(on: core) else {
            panic(notStartedReason)
        }

        let ticked = served == .tick

        // The core's own record, not the thread's words: a box's tick is taken at EL1, once the box
        // has left EL0, and the record still names it then.
        // Valid for the same reason.
        if ticked, let running = unsafe devices?.domainCode[core.rawValue].load(ordering: .relaxed),
            running != noDomainCode
        {
            // Valid for the same reason.
            unsafe devices?.noteTick(inCodeOf: running, on: core)
        }

        #if SELFTEST_INTERRUPT_ALLOCATION
            if ticked {
                // Valid as `history` is: an allocation the heap must refuse.
                unsafe history.append(tickCount)
            }
        #endif

        return served
    }
}
