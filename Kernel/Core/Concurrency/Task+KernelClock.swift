import _Concurrency

extension Task where Success == Never, Failure == Never {
    /// Suspends the calling task for `duration` at least, by the hardware counter: the standard
    /// spelling, `try await Task.sleep(for:)`, over ``KernelClock``.
    ///
    /// - Throws: `CancellationError` when the task is cancelled before or during the sleep.
    static func sleep(for duration: Duration) async throws(CancellationError) {
        try await KernelClock.sleep(for: duration)
    }
}
