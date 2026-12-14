import Dispatch
import Support
import Synchronization
import Testing

@Suite("SpinLock")
struct SpinLockTests {
    /// A counter that only the lock's holder touches, shared by the host's threads.
    private final class GuardedCounter: @unchecked Sendable {
        let lock = SpinLock()
        var value = 0
    }

    /// How many host threads take the lock at once: more than the Mac has cores, so holders are
    /// also preempted while they hold it.
    private static let threadCount = 16

    /// How many times each thread takes it.
    private static let roundsPerThread = 20_000

    @Test("keeps a counter exact under contention from host threads")
    func keepsACounterExactUnderContention() {
        let counter = GuardedCounter()

        DispatchQueue.concurrentPerform(iterations: Self.threadCount) { _ in
            for _ in 0..<Self.roundsPerThread {
                counter.lock.acquire()

                // A read and a write apart, so a second holder would lose an increment.
                let seen = counter.value
                counter.value = seen + 1
                counter.lock.release()
            }
        }

        #expect(counter.value == Self.threadCount * Self.roundsPerThread)
    }

    @Test("refuses a second taker until it is given back")
    func refusesASecondTaker() {
        let lock = SpinLock()

        let first = lock.tryAcquire()
        let second = lock.tryAcquire()
        #expect(first)
        #expect(!second)

        lock.release()
        let afterRelease = lock.tryAcquire()
        #expect(afterRelease)
    }

    @Test("calls the spin hook while it waits, and not when the lock is free")
    func callsTheSpinHookOnlyWhileWaiting() {
        let shared = SpinHookWitness()
        var spins = 0

        shared.lock.acquire { spins += 1 }
        #expect(spins == 0)

        let released = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            // The holder gives the lock back only after the waiter below has spun.
            while !shared.waiterSpun.load(ordering: .acquiring) {}
            shared.lock.release()
            released.signal()
        }

        shared.lock.acquire {
            spins += 1
            shared.waiterSpun.store(true, ordering: .releasing)
        }

        released.wait()
        #expect(spins > 0)
        shared.lock.release()
    }

    /// A lock, and a flag a waiter raises from its spin hook.
    private final class SpinHookWitness: Sendable {
        let lock = SpinLock()
        let waiterSpun = Atomic<Bool>(false)
    }
}
