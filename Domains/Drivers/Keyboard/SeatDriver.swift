import KeyboardLayout
import Screen
import SomeGraphics
import someOS

/// One input device per life. The compositor owns the shared clock and routing policy.
public struct SeatGrant: ~Copyable, Sendable {
    let device: VirtioDevice
    let allowance: PageAllowance
    let output: Sender<SeatPacket>
    let mode: PointerMode?
    let size: DesktopSize
    let now: @Sendable () -> UInt64
    let restartOnPress: Bool

    public init(
        device: consuming VirtioDevice, allowance: consuming PageAllowance, output: consuming Sender<SeatPacket>,
        mode: PointerMode?, size: DesktopSize, now: @escaping @Sendable () -> UInt64, restartOnPress: Bool
    ) {
        self.device = device
        self.allowance = allowance
        self.output = output
        self.mode = mode
        self.size = size
        self.now = now
        self.restartOnPress = restartOnPress
    }
}

/// A bounded eventq reader shared by the graphics keyboard, mouse and tablet.
public enum SeatDriver: DomainProgram {
    public static let name: StaticString = "input"

    public static func run(_ grant: borrowing SeatGrant) async {
        var slots: [Keyboard.Slot] = []
        for _ in 0..<Keyboard.allowancePages {
            let slot = Keyboard.Slot()
            guard let page = try? grant.allowance.take(pages: 1),
                (try? slot.submit(page, to: grant.device)) != nil
            else { return }
            slots.append(slot)
        }

        let source: SeatSource
        switch grant.mode {
        case nil: source = .keyboard
        case .relative: source = .mouse
        case .absolute: source = .tablet
        }
        var layout = USKeyboard()
        var decoder = PointerDecoder(grant.mode ?? .relative, size: grant.size)
        var samples: [PointerSample] = []
        var keys: [SeatPacket] = []
        var dropped = false

        do throws(ChannelError) {
            try await grant.output.send(.reset(source, grant.now()))
            while true {
                for slot in slots {
                    let event: Keyboard.Word?
                    do throws(VirtioError) {
                        event = try await slot.collect(on: grant.device, layout: &layout)
                    } catch {
                        return
                    }
                    guard let event else {
                        dropped = true
                        continue
                    }
                    let sync = event.type == InputCode.sync && event.code == InputCode.report
                    if source == .keyboard {
                        if event.type == InputCode.sync && event.code == InputCode.dropped {
                            dropped = true
                        }
                        if event.type == InputCode.key && event.code < 256 && (0...2).contains(event.value) {
                            if keys.count == Keyboard.allowancePages {
                                dropped = true
                            } else {
                                let text = event.byte.flatMap { $0 >= 32 ? $0 : nil }
                                keys.append(.key(event.code, event.value, text, layout.modifiers, grant.now()))
                            }
                        }
                    } else if !decoder.receive(event.type, event.code, event.value, into: &samples) {
                        dropped = true
                    }

                    guard sync else { continue }
                    let time = grant.now()
                    if dropped {
                        layout = USKeyboard()
                        decoder = PointerDecoder(grant.mode ?? .relative, size: grant.size)
                        try await grant.output.send(.reset(source, time))
                        dropped = false
                    } else {
                        for key in keys { try await grant.output.send(key) }
                        for sample in samples {
                            try await grant.output.send(.pointer(source, sample, time))
                            if grant.restartOnPress && sample.buttons != 0 {
                                preconditionFailure("input restart during capture")
                            }
                        }
                    }
                    keys.removeAll(keepingCapacity: true)
                    samples.removeAll(keepingCapacity: true)
                }
            }
        } catch {
            return
        }
    }
}
