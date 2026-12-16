import Arch

/// The way from a typed domain's own code into the kernel.
extension TypedDomain {
    private static let noOutcomeReason: StaticString = "kernel code a typed domain called returned nothing"

    /// Runs `body` as kernel code: on the thread's own stack, not the stack the domain's own code
    /// runs on, and at a raised depth, so on a domain's thread what `body` allocates comes from the
    /// kernel's heap, and a fault in it stops the kernel.
    ///
    /// Every kernel entry a domain's code can reach goes through it: the capabilities' services, the
    /// job hook, the free of a kernel block. The stack comes first: however deep the domain's code
    /// went, the kernel's frames are on a stack it cannot have filled, and a fault before the depth
    /// is raised is still the domain's own.
    ///
    /// Entered from own code, it takes the kernel lock for `body` and gives it up after; entered from
    /// kernel code, which holds the lock already, it leaves the lock alone. The lock is taken only
    /// once the depth is raised: a tick that preempted the waiting thread at depth 0 would have it
    /// take the lock again to yield.
    static func asKernel<Result, Failure: Error>(_ body: () throws(Failure) -> Result) throws(Failure) -> Result {
        var outcome: Swift.Result<Result, Failure>?
        let fromOwnCode = OwnCode.isRunning

        Machine.onKernelStack {
            Machine.enterKernel()

            if fromOwnCode {
                OwnCode.takeKernelLock()
            }

            defer {
                if fromOwnCode {
                    OwnCode.giveKernelLockUp()
                }

                Machine.leaveKernel()
            }

            outcome = Swift.Result { () throws(Failure) -> Result in try body() }
        }

        #if SELFTEST_DOMAIN_STOPS
            PlannedStop.afterEntry()
        #endif

        guard let outcome else {
            panic(noOutcomeReason)
        }

        return try outcome.get()
    }
}
