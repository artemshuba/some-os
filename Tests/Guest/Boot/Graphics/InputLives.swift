#if GRAPHICS_DEMO
    import Arch
    import Drivers
    import Keyboard
    import Screen
    import SomeGraphics
    import Support
    import someOS

    /// A fresh grant after reset. Retain the reporting channel across driver lives.
    struct InputLives {
        private final class Life {
            private let port: VirtioPort
            private let mode: PointerMode?
            private let restart: Bool
            private let events: Sender<SeatPacket>
            private let account = PageAccount(pageLimit: Keyboard.allowancePages)
            private var starts = 0
            private var quiet = true

            init(
                _ device: consuming VirtioDomainDevice, _ mode: PointerMode?, _ events: borrowing Sender<SeatPacket>,
                restart: Bool
            ) {
                port = VirtioPort(device)
                self.mode = mode
                self.restart = restart
                self.events = DomainServices.duplicate(events, heldBy: .kernel)
            }

            func grant(for domain: TypedDomain) -> SeatGrant {
                if starts > 0 && (!port.isQuiet || account.pagesInUse != 0) { quiet = false }
                starts += 1
                return SeatGrant(
                    device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
                    output: DomainServices.duplicate(events, heldBy: domain.holder),
                    mode: mode, now: { Machine.readCounter() }, restartOnPress: restart && starts == 1)
            }

            func released(_ ends: [DomainEnd]) -> Bool {
                return quiet && port.isQuiet && account.pagesInUse == 0 && starts == (restart ? 2 : 1)
                    && ends.count == starts && (!restart || ends[0].isFaultInCode)
                    && (ends.last?.isStop == true || ends.last?.isFinish == true)
            }
        }

        private let life: Life
        private let supervisor = Supervisor(TypedDomain(name: SeatDriver.name))

        private init(
            _ device: consuming VirtioDomainDevice, _ mode: PointerMode?, _ events: borrowing Sender<SeatPacket>,
            restart: Bool
        ) {
            life = Life(device, mode, events, restart: restart)
            supervisor.start(SeatDriver.self, grantingEachLife: life.grant)
        }

        func finish() -> Bool {
            supervisor.stop()
            supervisor.join()
            return life.released(supervisor.recentEndings)
        }

        static func start(
            _ keyboard: consuming VirtioDomainDevice?, _ pointer: consuming PointerPort?,
            _ events: borrowing Sender<SeatPacket>, restart: Bool
        ) -> [InputLives] {
            var drivers: [InputLives] = []
            if let keyboard { drivers.append(InputLives(keyboard, nil, events, restart: false)) }
            if let pointer {
                let mode: PointerMode
                switch pointer.kind {
                case .mouse: mode = .relative
                case .tablet(let x, let y): mode = .absolute(x.lowerBound, x.upperBound, y.lowerBound, y.upperBound)
                case .keyboard: preconditionFailure("keyboard in pointer slot")
                }
                drivers.append(InputLives(pointer.device, mode, events, restart: restart))
            }
            return drivers
        }
    }
#endif
