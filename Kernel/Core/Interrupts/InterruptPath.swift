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
/// A tick preempts a typed domain's own code (``OwnCode/isPreemptible``): the bottom layer then
/// returns to `kernelPreempted`, in thread context, before the interrupted code. Nothing else is
/// ever preempted, so kernel code still runs until it gives the CPU away.
///
/// - Context: Interrupt, with interrupts masked, on the interrupted code's stack. Returns.
@c(kernelInterrupt)
public func kernelInterrupt() -> Bool {
    ExceptionContext.enter()
    let ticked = InterruptPath.handle()
    ExceptionContext.leave()
    return ticked && OwnCode.isPreemptible
}

/// What the interrupt handlers own, and what they tell the rest of the kernel.
///
/// Thread context hands the interrupt controller, the timer and the timer's line to the handlers
/// once, in ``start(controller:timer:timerLine:)``, and holds none of them after. Every core's
/// handler serves its interrupts with the same three: the controller's CPU interface and private
/// lines, and the timer, are each core's own behind the same addresses and registers, so a core's
/// handler only borrows them and acts on its own. What the handlers tell thread context is how
/// many ticks each core's timer has delivered, which thread context only reads.
///
/// A handler allocates nothing, takes no lock, has no loop and prints nothing. Its one way out
/// other than returning is `panic`, on an interrupt nothing enabled.
enum InterruptPath {
    /// The devices the handlers serve interrupts with, and their counts.
    private struct Devices: ~Copyable {
        /// The controller each handler acknowledges and completes interrupts at, at its own core's
        /// CPU interface.
        let controller: InterruptController

        /// The timers whose ticks the handlers acknowledge, each its own core's.
        let timer: Timer

        /// The timers' interrupt line, a private one with the same number on every core (Arm DDI
        /// 0487 M.d, D12.2.4), which tells a tick from any other interrupt.
        let timerLine: InterruptLine

        /// The core whose ticks are the kernel's time: the boot core, which started the path.
        let timekeeper: CoreIndex

        /// How many ticks each core's timer has delivered since that core joined the path, by
        /// core number. Each counter is written only by its own core's handler, in one atomic add.
        let ticks: PerCore<Atomic<UInt64>>

        /// How many ticks the timekeeper's timer has delivered: the kernel's time.
        var time: UInt64 {
            tickCount(of: timekeeper)
        }

        /// How many ticks `core`'s timer has delivered.
        borrowing func tickCount(of core: CoreIndex) -> UInt64 {
            ticks[core.rawValue].load(ordering: .relaxed)
        }

        /// Serves one interrupt on `core`, the core that runs it: takes it from the controller,
        /// acknowledges the timer's tick and counts it, and completes it at the controller.
        /// Returns whether it was a tick.
        ///
        /// The timer moves its deadline before the interrupt is completed, because its interrupt
        /// is level-sensitive: completed first, it would still be asserted and be taken again at
        /// once.
        borrowing func serve(on core: CoreIndex) -> Bool {
            // Nil here is a withdrawn interrupt, which needs no completion.
            guard let interrupt = controller.acknowledge() else {
                return false
            }

            guard interrupt.id == timerLine.id else {
                panic(InterruptPath.unexpectedInterruptReason)
            }

            timer.acknowledgeTick()
            ticks[core.rawValue].wrappingAdd(1, ordering: .relaxed)
            controller.complete(interrupt)
            return true
        }

        /// Turns on the calling core's own half of the devices: its CPU interface, its timer, and
        /// the timer's line at its bank of the controller. The timer starts before its line is
        /// enabled, so a deadline the core's timer held from before is gone by then.
        borrowing func startThisCore() throws(DiscoveryError) {
            controller.prepareThisCore()
            timer.startOnThisCore()
            try controller.enable(timerLine)
        }
    }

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

    /// Why the handler stops the kernel when an interrupt arrives that it has no line for. Only the
    /// timer's line is enabled, so another interrupt means the controller was left with one on.
    private static let unexpectedInterruptReason: StaticString = "an interrupt arrived that nothing enabled"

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
        // Valid by the first half of the discipline on `devices`: this is the one write, and
        // interrupts are still masked.
        unsafe devices = Devices(
            controller: controller,
            timer: timer,
            timerLine: timerLine,
            timekeeper: Machine.coreIndex,
            ticks: PerCore { _ in Atomic(0) }
        )

        Machine.unmaskInterrupts()
    }

    /// Turns on the calling core's half of the devices and lets it take interrupts: the start of
    /// every core but the boot core.
    ///
    /// - Context: A core's start, with interrupts masked, after ``start(controller:timer:timerLine:)``.
    static func startThisCore() {
        do {
            // Valid by the second half of the discipline on `devices`: a read.
            guard try unsafe devices?.startThisCore() != nil else {
                panic(notStartedReason)
            }
        } catch {
            panic(error.reason)
        }

        Machine.unmaskInterrupts()
    }

    /// Serves one interrupt on the calling core; returns whether it was a tick.
    ///
    /// File-private, so that only ``kernelInterrupt()`` calls it, and so only the CPU taking an
    /// interrupt.
    ///
    /// - Context: Interrupt.
    fileprivate static func handle() -> Bool {
        // Valid by the second half of the discipline on `devices`: a read.
        guard let ticked = unsafe devices?.serve(on: Machine.coreIndex) else {
            panic(notStartedReason)
        }

        #if SELFTEST_INTERRUPT_ALLOCATION
            if ticked {
                // Valid as `history` is: an allocation the heap must refuse.
                unsafe history.append(tickCount)
            }
        #endif

        return ticked
    }
}
