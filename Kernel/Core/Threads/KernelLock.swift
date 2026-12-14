import Arch
import Support
import Synchronization

/// The one lock of the kernel's code: held by the core that runs kernel code, and by no other.
///
/// Every discipline the compiler cannot check (the run queue, the kernel heap, the registry, the
/// executor's jobs, the sleepers) says that thread context never overlaps itself. With several
/// cores that holds because kernel code runs only under this lock. A typed domain's own code, a box at
/// EL0 and an idle core's wait run without it, so those run on every core at once.
///
/// - The boot core takes it as the kernel starts, and every other core as it joins the scheduler.
/// - A thread gives it up only where it stops running kernel code: before a domain's own code
///   (`OwnCode`), as it runs a box, and during idle waits (``waitForInterrupt()``). It takes it
///   back before it runs kernel code again.
/// - A switch hands it over: the leaving thread holds it on its core, and the thread it switches to
///   goes on holding it there.
///
/// No interrupt handler takes it, so a core waiting for it still takes its ticks and signals; a
/// panic's stop signal reaches it there. It records which core holds it, so a core can tell that it
/// holds it, and a second take or a release by the wrong core is a panic, not a hang.
///
/// - Context: Thread, on any core.
enum KernelLock {
    /// The lock's word.
    private static let lock = SpinLock()

    /// One more than the number of the core that holds the lock, or ``noOwner``. Each core writes
    /// it only while it holds the lock, and compares it only with its own number, which no other
    /// core writes.
    private static let owner = Atomic<Int>(0)

    /// The value of ``owner`` while nobody holds the lock.
    private static let noOwner = 0

    private static let takenTwiceReason: StaticString = "the kernel lock was taken twice by one core"
    private static let notHeldReason: StaticString = "kernel code ran without the kernel lock"

    /// Whether the calling core holds the lock.
    static var isHeldHere: Bool {
        owner.load(ordering: .relaxed) == ownerValue(of: Machine.coreIndex)
    }

    /// Takes the lock for the calling core, waiting while another holds it. A panic on another core
    /// halts the waiter: by its stop signal, or, with interrupts masked, by the check the wait makes.
    ///
    /// - Context: Thread.
    static func acquire() {
        let core = Machine.coreIndex

        guard owner.load(ordering: .relaxed) != ownerValue(of: core) else {
            panic(takenTwiceReason)
        }

        lock.acquire(whileSpinning: pauseOrHaltForPanic)
        owner.store(ownerValue(of: core), ordering: .relaxed)
    }

    /// Gives the lock up.
    ///
    /// - Context: Thread, on the core that holds it.
    static func release() {
        requireHeld()
        owner.store(noOwner, ordering: .relaxed)
        lock.release()
    }

    /// Panics unless the calling core holds the lock: the check of every entry to the scheduler
    /// and the kernel heap.
    static func requireHeld() {
        guard isHeldHere else {
            panic(notHeldReason)
        }
    }

    /// Gives the lock up, waits for an interrupt, and takes the lock back: the idle core's wait.
    ///
    /// Interrupts are masked across the release and the wait, so a signal another core sends just
    /// after the release is not served before the wait, which would then miss it: a pending
    /// interrupt ends `wfi` whatever `PSTATE.I` says (Arm DDI 0487 M.d, D1.7.2.1, RVRLPB), and is
    /// served once they are unmasked. The core is marked as waiting from before the release until
    /// the wait ends (``InterruptPath/isWaitingForInterrupt(_:)``).
    ///
    /// - Context: Thread, holding the lock, with interrupts unmasked.
    static func waitForInterrupt() {
        Machine.maskInterrupts()
        InterruptPath.noteWaitingForInterrupt(true)
        release()
        Machine.waitForInterrupt()
        InterruptPath.noteWaitingForInterrupt(false)
        Machine.unmaskInterrupts()
        acquire()
    }

    /// What ``owner`` holds while `core` holds the lock.
    private static func ownerValue(of core: CoreIndex) -> Int {
        core.rawValue + 1
    }
}
