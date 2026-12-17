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
            let timer = try? FrameRelay(ports.first.second, events.first),
            let back = try? LayerSession(.back, ports.second.first, events.first),
            let front = try? LayerSession(.front, ports.second.second, events.first)
        else { return }

        let driver = DisplayRelay(ports.first.first, links.first, events.first)
        var display = LayerDisplay(links.second)
        let incoming = events.second

        await withDiscardingTaskGroup { group in
            group.addTask { await driver.listen() }
            group.addTask { await timer.listen() }
            group.addTask { await back.serve() }
            group.addTask { await front.serve() }
            await serve(grant, incoming, back, front, &display)
            group.cancelAll()
        }
    }

    private static func serve(
        _ grant: borrowing LayerGrant, _ events: borrowing Receiver<LayerSession.Event>,
        _ back: LayerSession, _ front: LayerSession, _ display: inout LayerDisplay
    ) async {
        guard var base = try? LayerImage(grant.allowance), var top = try? LayerImage(grant.allowance),
            await display.connect()
        else { return }

        var scene = LayerScene()
        var motion = FrameLoop()
        var clients = 2

        while let event = try? await events.receive() {
            if event.first == FrameRelay.pulse {
                guard await motion.frame(&scene, base.pixels, top.pixels, &display, back, front, grant) else { return }
                continue
            }

            guard event.first < 2 else { return }
            guard let owner = LayerID.Owner(rawValue: event.first) else {
                if -event.first <= display.life { continue }
                guard await display.connect() else { return }

                if display.count > 0 {
                    guard await display.present(scene, base.pixels, top.pixels, copied: 0, grant) else {
                        return
                    }
                }

                continue
            }

            guard let request = event.second else {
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
