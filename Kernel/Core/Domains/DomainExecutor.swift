import _Concurrency

/// The executor a typed domain's jobs run on, one per domain, so the runtime tells domains apart.
///
/// It keeps no queue: every job, whichever executor it is given to, goes through
/// ``KernelExecutor/enqueue(_:)``, which sends it to the domain whose arena holds it. The domain's
/// thread runs it there (``TypedDomain``).
///
/// A class only to be a `SerialExecutor`; it has no state.
///
/// - Context: Thread.
final class DomainExecutor: SerialExecutor {
    /// Takes a job the runtime gives this executor, and routes it as every job is.
    func enqueue(_ job: consuming ExecutorJob) {
        KernelExecutor.enqueue(UnownedJob(job))
    }
}
