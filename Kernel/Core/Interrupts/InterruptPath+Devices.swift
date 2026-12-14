import Arch
import Drivers
import Support
import Synchronization

extension InterruptPath {
    /// The devices the handlers serve interrupts with, and their counts.
    struct Devices: ~Copyable {
        /// Why the handler stops the kernel when an interrupt arrives that it has no line for. Only
        /// the timer's line and the two signals are enabled, so another interrupt means the
        /// controller was left with one on.
        private static let unexpectedInterruptReason: StaticString = "an interrupt arrived that nothing enabled"

        /// Where the interrupted domain's holder word starts in ``domainCodeAtOnce``, and the bits of
        /// the other's below it.
        private static let holderPairShift: UInt64 = 32
        private static let holderPairMask: UInt64 = 0xffff_ffff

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

        /// The signal that gets an idle core out of its wait; its handler only completes it.
        let wakeSignal: CoreSignal

        /// The signal that halts a core for another's panic.
        let stopSignal: CoreSignal

        /// Each core's CPU interface as a bit of a target list, by core number; zero until the
        /// core has joined the path. Each is written once, by its own core.
        let targets: PerCore<Atomic<UInt8>>

        /// The cores halted by the stop signal, or by their own losing panic, one bit each.
        let stopped: Atomic<UInt8>

        /// Which domain's code each core runs without the kernel lock, by core number: a typed
        /// domain's own code or a box at EL0, as the domain's holder word, or zero. Each is written
        /// only by its own core, in thread context, as it gives the lock up for that code and takes
        /// it back (``InterruptPath/noteDomainCode(of:)``).
        let domainCode: PerCore<Atomic<UInt64>>

        /// The last two domains a tick found running their code at once: the interrupted one's
        /// holder word in the high half, the other core's in the low half; zero for none.
        let domainCodeAtOnce: Atomic<UInt64>

        /// Whether each core waits for an interrupt, by core number: set before it gives the
        /// kernel lock up to wait, cleared as the wait ends, before it serves what ended it. Each
        /// is written only by its own core (``InterruptPath/noteWaitingForInterrupt(_:)``).
        let waitingForInterrupt: PerCore<Atomic<Bool>>

        /// The holder words in ``domainCodeAtOnce``, or nil for none.
        var domainsSeenAtOnce: (UInt64, UInt64)? {
            let pair = domainCodeAtOnce.load(ordering: .relaxed)

            guard pair != 0 else {
                return nil
            }

            return (pair >> Self.holderPairShift, pair & Self.holderPairMask)
        }

        /// How many ticks the timekeeper's timer has delivered: the kernel's time.
        var time: UInt64 {
            tickCount(of: timekeeper)
        }

        /// How many ticks `core`'s timer has delivered.
        borrowing func tickCount(of core: CoreIndex) -> UInt64 {
            ticks[core.rawValue].load(ordering: .acquiring)
        }

        /// Serves one interrupt on `core`, the core that runs it: takes it from the controller,
        /// acknowledges the timer's tick and counts it, or takes a wake-up, and completes it at
        /// the controller; halts for good on the stop signal. Returns whether it was a tick.
        ///
        /// The timer moves its deadline before the interrupt is completed, because its interrupt
        /// is level-sensitive: completed first, it would still be asserted and be taken again at
        /// once.
        borrowing func serve(on core: CoreIndex) -> Bool {
            // Nil here is a withdrawn interrupt, which needs no completion.
            guard let interrupt = controller.acknowledge() else {
                return false
            }

            if interrupt.id == timerLine.id {
                timer.acknowledgeTick()
                // A reader that sees this tick must also see the end of the preceding idle wait.
                ticks[core.rawValue].wrappingAdd(1, ordering: .releasing)
                controller.complete(interrupt)
                return true
            }

            switch controller.signal(of: interrupt) {
            case wakeSignal:
                // The wait it ends was all it was for: the idle core looks at the run queue next.
                controller.complete(interrupt)
                return false
            case stopSignal:
                // Never completed: the core takes nothing more.
                stopped.bitwiseOr(core.bit, ordering: .releasing)
                Machine.halt()
            default:
                panic(Self.unexpectedInterruptReason)
            }
        }

        /// Records, for a tick on `core` while it runs the code of the domain whose holder word is
        /// `holder`, another core that runs another domain's code now, if one does.
        borrowing func noteTick(inCodeOf holder: UInt64, on core: CoreIndex) {
            for number in 0..<CoreIndex.limit where number != core.rawValue {
                let other = domainCode[number].load(ordering: .relaxed)

                if other != 0 && other != holder {
                    domainCodeAtOnce.store(
                        holder << Self.holderPairShift | other & Self.holderPairMask,
                        ordering: .relaxed)
                    return
                }
            }
        }

        /// Turns on the calling core's own half of the devices: its CPU interface, its timer, the
        /// timer's line and the two signals at its bank of the controller; then records where
        /// other cores send it signals. The timer starts before its line is enabled, so a deadline
        /// the core's timer held from before is gone by then.
        borrowing func startThisCore(_ core: CoreIndex) throws(DiscoveryError) {
            controller.prepareThisCore()
            timer.startOnThisCore()
            try controller.enable(timerLine)
            enableSignals(on: core)
        }

        /// Enables the two signals at the calling core's bank of the controller, then records where
        /// other cores send it signals: from then on they may.
        borrowing func enableSignals(on core: CoreIndex) {
            controller.enable(wakeSignal)
            controller.enable(stopSignal)
            targets[core.rawValue].store(controller.thisCoreTargets(), ordering: .releasing)
        }

        /// Sends `signal` to every core in `cores` but the calling one that has joined; returns
        /// the cores it went to, one bit each.
        borrowing func send(_ signal: CoreSignal, to cores: UInt8, from core: CoreIndex) -> UInt8 {
            var interfaces: UInt8 = 0
            var sentTo: UInt8 = 0

            for number in 0..<CoreIndex.limit where number != core.rawValue && cores & 1 << number != 0 {
                let target = targets[number].load(ordering: .acquiring)

                if target != 0 {
                    interfaces |= target
                    sentTo |= 1 << number
                }
            }

            if interfaces != 0 {
                controller.send(signal, to: interfaces)
            }

            return sentTo
        }
    }
}
