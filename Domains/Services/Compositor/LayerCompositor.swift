import Screen
import SomeGraphics
import someOS

/// Event-driven composition. Only the main task mutates the scene and submits to the display.
public enum LayerCompositor: DomainProgram {
    /// Diagnostic prefix.
    public static let name: StaticString = "layers"

    /// Reserve two complete images before serving either client.
    public static var allowancePages: Int { 2 * LayerImage.pages }

    public static func run(_ grant: borrowing LayerGrant) async {
        guard let ports = try? await grant.ports.receive(),
            let events = try? makeChannel(of: LayerSession.Event.self, capacity: 6),
            let links = try? makeChannel(of: DisplayLink?.self, capacity: 2),
            let timer = try? FrameRelay(ports.first.first.second, events.first),
            let back = try? LayerSession(.back, ports.second.first, events.first),
            let front = try? LayerSession(.front, ports.second.second, events.first)
        else { return }

        var seat = LayerSeat()
        let relay: SeatRelay?
        if let input = ports.first.second {
            guard let sender = try? events.first.duplicate() else { return }
            relay = SeatRelay(input.first, sender)
            seat.back = consume input.second.first
            seat.front = consume input.second.second
        } else {
            relay = nil
        }
        let driver = DisplayRelay(ports.first.first.first, links.first, events.first)
        var display = LayerDisplay(links.second)
        let incoming = events.second

        await withDiscardingTaskGroup { group in
            group.addTask { await driver.listen() }
            group.addTask { await timer.listen() }
            group.addTask { await back.serve() }
            group.addTask { await front.serve() }
            if let relay { group.addTask { await relay.listen() } }
            await serve(grant, incoming, back, front, &display, &seat)
            group.cancelAll()
        }
    }

    private static func serve(
        _ grant: borrowing LayerGrant, _ events: borrowing Receiver<LayerSession.Event>,
        _ back: LayerSession, _ front: LayerSession, _ display: inout LayerDisplay, _ seat: inout LayerSeat
    ) async {
        guard var base = try? LayerImage(grant.allowance), var top = try? LayerImage(grant.allowance),
            await display.connect()
        else { return }

        var scene = LayerScene()
        var motion = FrameLoop()
        var clients = 2

        while let event = try? await events.receive() {
            let owner: LayerID.Owner
            switch event.first {
            case .closed, .window: return
            case .client(let client): owner = client
            case .input(let packet):
                let old = display.cursor
                seat.accept(packet, display.output, &motion)
                display.cursor = seat.cursor
                if display.count > 0 && old != display.cursor {
                    guard await display.present(scene, base.pixels, top.pixels, copied: 0, grant, intermediate: true)
                    else { return }
                }
                if case .reset(let source, _) = packet {
                    await grant.console.write("input ready \(source.rawValue)")
                }
                continue
            case .pulse:
                guard await motion.frame(&scene, base.pixels, top.pixels, &display, back, front, grant) else { return }
                continue
            case .display(let life):
                if life <= display.life { continue }
                guard await display.connect() else { return }

                if display.count > 0 {
                    guard await display.present(scene, base.pixels, top.pixels, copied: 0, grant) else {
                        return
                    }
                }

                continue
            }

            guard let request = event.second else {
                seat.disconnect(owner)
                clients -= 1
                if clients == 0 { return }

                if owner == .front {
                    top.abandon()
                } else {
                    base.abandon()
                }

                motion.cancel(owner)
                scene.disconnect(owner)

                guard await display.present(scene, base.pixels, top.pixels, copied: 0, grant) else {
                    return
                }

                await grant.console.write("departed \(owner.rawValue)")
                if owner == .front { try? await grant.departed.send(true) }
                continue
            }

            let session = owner == .back ? back : front

            if let animation = request.animation {
                guard await motion.command(animation, by: owner, in: scene, answering: session, grant) else { return }
                continue
            }

            let reply: LayerRequest.Reply

            if owner == .back {
                reply = base.accept(request, by: owner, in: &scene)
            } else {
                reply = top.accept(request, by: owner, in: &scene)
            }

            if reply.first == .shown {
                motion.cancel(owner)
                let copied = reply.second == nil ? 0 : LayerOutput.imageBytes
                guard await display.present(scene, base.pixels, top.pixels, copied: copied, grant) else {
                    return
                }
            }

            try? await session.answers.send(reply)
        }
    }
}
