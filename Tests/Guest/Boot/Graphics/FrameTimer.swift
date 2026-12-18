#if GRAPHICS_DEMO
    import Arch
    import someOS

    /// A kernel task owns the sleep and the two channels. Only numbers cross into the domain.
    /// Unchecked because only the serving task takes the endpoints. Boot only waits for completion.
    final class FrameTimer: @unchecked Sendable {
        /// Both endpoints have been dropped.
        let done = Event()

        /// The timer ends when the compositor closes its deadline sender.
        private var requests: Receiver<UInt64>?

        /// Single-use wake signal for each accepted request.
        private var pulses: Sender<Bool>?

        init(requests: consuming Receiver<UInt64>, pulses: consuming Sender<Bool>) {
            self.requests = consume requests
            self.pulses = consume pulses
        }

        /// Wait until the domain exits, then release the boot thread.
        func run() async {
            if let requests = requests.take(), let pulses = pulses.take() {
                await serve(requests, pulses)
            }

            done.signal()
        }

        /// Recheck the hardware counter after every sleep. A late request needs no extra tick.
        private func serve(_ requests: borrowing Receiver<UInt64>, _ pulses: borrowing Sender<Bool>) async {
            while let deadline = try? await requests.receive() {
                var now = Machine.readCounter()

                while now < deadline {
                    let frequency = Machine.counterFrequency
                    guard frequency > 0, frequency <= 10_000_000_000, deadline - now <= frequency else { return }
                    let remaining = deadline - now
                    let ns = (remaining * 1_000_000_000 + frequency - 1) / frequency
                    guard (try? await Task.sleep(for: .nanoseconds(Int64(ns)))) != nil else { return }
                    now = Machine.readCounter()
                }

                guard (try? await pulses.send(true)) != nil else { return }
            }
        }
    }
#endif
