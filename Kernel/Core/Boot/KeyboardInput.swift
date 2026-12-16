#if EFI_KERNEL
    import Drivers
    import Keyboard
    import Support
    import someOS

    /// The kernel lock serializes the boot reader and the supervisor's grant maker.
    /// Each restart replaces the receiver and starts with fresh modifier state.
    /// - Context: Thread, after domain services start.
    final class KeyboardInput {
        /// One byte per page at most in a full batch of events.
        private static let capacity = Keyboard.allowancePages

        /// The current life sends readiness followed by terminal bytes.
        private var events: Receiver<KeyboardEvent>?

        /// Starts a driver if the device tree yielded a keyboard. A missing keyboard never
        /// delays a serial boot. The supervisor's watch thread retains it until the driver ends.
        init?(_ device: consuming VirtioDomainDevice?) {
            guard let device else { return nil }
            let port = VirtioPort(device)
            let supervisor = Supervisor(TypedDomain(name: Keyboard.name))

            supervisor.start(Keyboard.self) { domain in
                let channel = DomainServices.makeChannel(
                    of: KeyboardEvent.self, capacity: Self.capacity, senderHeldBy: domain.holder,
                    receiverHeldBy: .kernel)
                self.events = consume channel.second
                let account = PageAccount(pageLimit: Keyboard.allowancePages)
                return KeyboardGrant(
                    device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
                    output: channel.first)
            }
        }

        /// Wait at most one second for the first life to populate its queue.
        func waitUntilReady() -> Bool {
            for _ in 0..<BootTicks.ticksPerSecond {
                if case .ready? = events?.receiveWithoutWaiting() { return true }
                Scheduler.sleep(ticks: 1)
            }
            return false
        }

        /// A delayed start or a new life can send another readiness event between bytes.
        func receive() -> UInt8? {
            guard case .byte(let byte)? = events?.receiveWithoutWaiting() else { return nil }
            return byte
        }
    }
#endif
