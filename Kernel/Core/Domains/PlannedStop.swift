#if SELFTEST_DOMAIN_STOPS
    import Arch
    import Support

    /// Ends a typed domain at a moment chosen by its number, so that a self-test can end it at every one in
    /// turn (``DomainStopsDemonstration``).
    ///
    /// Set on a domain (``TypedDomain/plannedStop``), it counts the moments over all the domain's lives, and
    /// acts once. A moment is the end of a kernel entry its own code made, after the kernel's work is done
    /// and before own code goes on: where a tick may preempt that code, and so where a stop may end it. Or it
    /// is a wait: the domain has no job to run, as all its tasks wait for something.
    ///
    /// - Context: Thread, as kernel code under the kernel lock, but ``afterEntry()``.
    final class PlannedStop {
        /// How the domain ends, and at which moments.
        enum Ending {
            /// Stopped as an entry ends, and its job abandoned as at a tick.
            case stopAfterEntry

            /// By a failed run-time check in its own code as an entry ends.
            case faultAfterEntry

            /// Stopped while its tasks wait.
            case stopWaiting
        }

        private static let wentOnReason: StaticString = "a typed domain went on past its stop"

        /// How the domain ends, and at which moments.
        let ending: Ending

        /// Which of the moments it ends at, counting from 1.
        let momentNumber: Int

        /// Asked to stop the domain just before it ends; nil when nobody is. Let go once asked.
        var supervisor: Supervisor?

        /// How many of the moments the domain has had.
        private var momentCount = 0

        /// Whether the moment came, and the domain was ended there.
        var hasEndedIt: Bool {
            momentCount >= momentNumber
        }

        init(_ ending: Ending, atMoment momentNumber: Int) {
            self.ending = ending
            self.momentNumber = momentNumber
        }

        /// Counts the entry that just ended, when own code of a domain made it, and ends the domain
        /// when its time has come.
        ///
        /// An abandoned frame releases nothing, so this one holds no reference: what it reads of the
        /// domain, it reads in kernel code.
        ///
        /// - Context: Thread, at the depth the entry was made from.
        static func afterEntry() {
            guard OwnCode.isPreemptible else {
                return
            }

            var due: Ending?

            Machine.onKernelStack {
                Machine.enterKernel()
                OwnCode.takeKernelLock()
                due = endingAfterEntry(of: Scheduler.current.domain)
                OwnCode.giveKernelLockUp()
                Machine.leaveKernel()
            }

            switch due {
            case .stopAfterEntry:
                // As a tick does: on the kernel's stack, with interrupts masked.
                Machine.onKernelStack {
                    Machine.maskInterrupts()
                    OwnCode.yieldPreempted()
                    panic(wentOnReason)
                }

            case .faultAfterEntry:
                preconditionFailure("the self-test of stops ends a typed domain by a fault")

            case .stopWaiting, nil:
                return
            }
        }

        /// Counts a wait of `domain`, which has no job to run, and stops it when its time has come.
        func beforeWait(of domain: TypedDomain) {
            if case .stopWaiting = ending, isDue() {
                domain.stop()
            }
        }

        /// Counts an entry of `domain`; asks for its stop and returns how it ends when this is the one.
        private static func endingAfterEntry(of domain: TypedDomain?) -> Ending? {
            guard let domain, let planned = domain.plannedStop else {
                return nil
            }

            switch planned.ending {
            case .stopWaiting:
                return nil

            case .stopAfterEntry:
                guard planned.isDue() else {
                    return nil
                }

                domain.stop()

            case .faultAfterEntry:
                guard planned.isDue() else {
                    return nil
                }
            }

            return planned.ending
        }

        /// Counts a moment; returns whether it is the one, and then has asked the supervisor to stop.
        private func isDue() -> Bool {
            momentCount += 1

            guard momentCount == momentNumber else {
                return false
            }

            supervisor?.stop()
            supervisor = nil
            return true
        }
    }
#endif
