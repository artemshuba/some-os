import Synchronization

/// A lock a core waits for by spinning: one word, taken with an acquiring exchange and given back
/// with a releasing store.
///
/// What one holder wrote before ``release()`` is seen by the next holder after ``acquire(whileSpinning:)``
/// returns: the release orders every earlier write before the word changes, and the acquire every
/// later read after it. A waiter reads the word with plain loads until it looks free, and only then
/// tries the exchange, so waiting cores do not fight over the word's cache line.
///
/// Not fair, not reentrant, and it does not say who holds it: the kernel's own locks keep that
/// themselves. Noncopyable, so a lock lives in one place, a static or an object, and every core
/// reaches the same word.
///
/// - Context: Any. It allocates nothing and calls nothing but `whileSpinning`.
public struct SpinLock: ~Copyable, Sendable {
    /// Whether the lock is held.
    private let held = Atomic<Bool>(false)

    /// A lock nobody holds.
    public init() {}

    /// Takes the lock, spinning until it is free, and calling `whileSpinning` once each time round
    /// while it waits: a waiter with interrupts masked looks there for a reason to stop.
    public borrowing func acquire(whileSpinning: () -> Void = {}) {
        while !tryAcquire() {
            repeat {
                whileSpinning()
            } while held.load(ordering: .relaxed)
        }
    }

    /// Takes the lock if it is free; returns whether it did.
    public borrowing func tryAcquire() -> Bool {
        !held.exchange(true, ordering: .acquiring)
    }

    /// Gives the lock back.
    ///
    /// - Precondition: the caller holds it.
    public borrowing func release() {
        held.store(false, ordering: .releasing)
    }
}
