import Arch
import Drivers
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

/// What the interrupt handler owns, and what it tells the rest of the kernel.
///
/// Thread context hands the interrupt controller, the timer and the timer's line to the handler
/// once, in ``start(controller:timer:timerLine:)``, and holds none of them after: the handler is
/// their one owner. What the handler tells thread context is one number, how many ticks it has
/// served, which thread context only reads.
///
/// The handler allocates nothing, takes no lock, has no loop and prints nothing. Its one way out
/// other than returning is `panic`, on an interrupt nothing enabled.
enum InterruptPath {
    /// The devices the handler serves interrupts with.
    private struct Devices: ~Copyable {
        /// The controller the handler acknowledges and completes interrupts at.
        var controller: InterruptController

        /// The timer whose ticks the handler acknowledges.
        var timer: Timer

        /// The timer's interrupt line, which tells a tick from any other interrupt.
        let timerLine: InterruptLine
    }

    /// How many ticks the timer has delivered since the path started.
    ///
    /// - Context: Thread.
    static var tickCount: UInt64 {
        ticks.load(ordering: .relaxed)
    }

    /// The handler's devices; nil until the path has started.
    ///
    /// The one variable the compiler cannot see is safe, exempted by hand. Its discipline:
    ///
    /// - it is written once, by ``start(controller:timer:timerLine:)``, in thread context with
    ///   interrupts masked, before they are first unmasked;
    /// - after that only ``handle()`` touches it, and the handler cannot interrupt itself: the CPU
    ///   masks interrupts when it takes one, and there is one CPU.
    ///
    /// So no two accesses ever overlap. Each use says which half makes it valid.
    nonisolated(unsafe) private static var devices: Devices? = nil

    /// How many ticks the timer has delivered since the path started.
    ///
    /// Written only by ``handle()`` and read by thread context. An `Atomic` because that is Swift
    /// 6's safe way to share a global between the two, with no exemption. Advanced in one atomic
    /// add, so it stays right however many writers there come to be.
    private static let ticks = Atomic<UInt64>(0)

    #if SELFTEST_INTERRUPT_ALLOCATION
        /// Every tick the handler served, kept in a growing array, so the handler allocates: the
        /// interrupt-allocation test requires the heap's panic in exception context.
        ///
        /// Valid as `devices` is: only the handler touches it.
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

    /// Hands the devices to the interrupt handler and lets the CPU take interrupts.
    ///
    /// The devices are in place before interrupts are unmasked, so an interrupt already pending,
    /// taken at once, finds them.
    ///
    /// - Context: Early boot, with interrupts masked. Called once.
    static func start(
        controller: consuming InterruptController,
        timer: consuming Timer,
        timerLine: consuming InterruptLine
    ) {
        // Valid by the first half of the discipline on `devices`: this is the one write, and
        // interrupts are still masked.
        unsafe devices = Devices(controller: controller, timer: timer, timerLine: timerLine)
        Machine.unmaskInterrupts()
    }

    /// Serves one interrupt: takes it from the controller, acknowledges the timer's tick and counts
    /// it, and completes it at the controller; returns whether it was a tick.
    ///
    /// The timer moves its deadline before the interrupt is completed, because its interrupt is
    /// level-sensitive: completed first, it would still be asserted and be taken again at once.
    ///
    /// File-private, so that only ``kernelInterrupt()`` calls it, and so only the CPU taking an
    /// interrupt: called from thread context, it would race the handler for `devices`.
    ///
    /// - Context: Interrupt.
    fileprivate static func handle() -> Bool {
        // Valid by the second half of the discipline on `devices`: this is the handler, the only
        // code that touches it once the path has started, and it cannot interrupt itself.
        guard unsafe devices != nil else {
            panic(notStartedReason)
        }

        // Valid for the same reason. Nil here is a withdrawn interrupt, which needs no completion.
        guard let interrupt = unsafe devices?.controller.acknowledge() else {
            return false
        }

        if unsafe interrupt.id == devices?.timerLine.id {
            // Valid for the same reason: still inside the handler.
            unsafe devices?.timer.acknowledgeTick()
            ticks.wrappingAdd(1, ordering: .relaxed)

            #if SELFTEST_INTERRUPT_ALLOCATION
                // Valid as `devices` is, in the handler: an allocation the heap must refuse.
                unsafe history.append(tickCount)
            #endif
        } else {
            panic(unexpectedInterruptReason)
        }

        // Valid for the same reason: still inside the handler.
        unsafe devices?.controller.complete(interrupt)
        return true
    }
}
