import Drivers
import Keyboard
import Support
import Terminal
import someOS

/// The watch thread owns only the current grant state. The boot thread owns the supervisor.
/// - Context: Thread, under the kernel lock.
struct KeyboardInput: ~Copyable {
    private final class Life {
        enum Phase { case starting, ready, stopping, ended }

        let port: VirtioPort
        var phase = Phase.starting
        var events: Receiver<KeyboardEvent>?

        init(over port: VirtioPort) {
            self.port = port
        }

        func grant(for domain: TypedDomain) -> KeyboardGrant {
            phase = .starting
            let channel = DomainServices.makeChannel(
                of: KeyboardEvent.self, capacity: Keyboard.allowancePages, senderHeldBy: domain.holder,
                receiverHeldBy: .kernel)
            events = consume channel.second
            let account = PageAccount(pageLimit: Keyboard.allowancePages)
            return KeyboardGrant(
                device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
                allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
                output: channel.first)
        }

        func end() {
            if events == nil && phase == .starting { port.close() }
            events = nil
            phase = .ended
        }

        /// Ignore queued input between the driver's exit and its supervisor replacing the grant.
        func poll() -> UInt8? {
            guard events?.isAbandoned == false else { return nil }
            switch events?.receiveWithoutWaiting() {
            case .ready?: phase = .ready
            case .byte(let byte)? where phase == .ready: return byte
            default: break
            }
            return nil
        }
    }

    private let life: Life
    private let supervisor = Supervisor(TypedDomain(name: Keyboard.name))

    init(over port: VirtioPort) {
        let life = Life(over: port)
        self.life = life
        supervisor.whenLetGo = life.end
        supervisor.start(Keyboard.self, grantingEachLife: life.grant)
    }

    /// The deadline belongs to startup, across all lives. A late keyboard may still come online.
    func waitUntilReady() -> BootInfo.Keyboard {
        let start = InterruptPath.tickCount
        while InterruptPath.tickCount &- start < BootTicks.ticksPerSecond {
            if life.phase == .ended { return .failed }
            _ = life.poll()
            if life.phase == .ready { return .ready }
            Scheduler.sleep(ticks: 1)
        }
        return .timeout
    }

    /// True only after the supervisor has finished with the last life.
    var hasEnded: Bool { life.phase == .ended }

    func receive() -> UInt8? { life.poll() }

    /// Suppress recovery before a shutdown flush can give another thread the CPU.
    func stop() {
        if life.phase != .ended { life.phase = .stopping }
        life.events = nil
        supervisor.stop()
    }

    func join() {
        supervisor.join()
    }
}
