import Screen
import SomeGraphics
import someOS

/// The manager is a separate entry point of the compositor. Clients never receive a display link.
public enum WindowServer: DomainProgram {
    public static let name: StaticString = "desktop"

    public static func run(_ grant: borrowing DesktopGrant) async {
        guard let ports = try? await grant.ports.receive(),
            let events = try? makeChannel(of: LayerSession.Event.self, capacity: 8),
            let links = try? makeChannel(of: DisplayLink?.self, capacity: 2),
            let timer = try? FrameRelay(ports.first.first.second, events.first),
            let back = try? WindowRelay(.back, ports.second.first, events.first),
            let front = try? WindowRelay(.front, ports.second.second, events.first),
            let input = try? events.first.duplicate()
        else { return }
        let seat = SeatRelay(ports.first.second, input)
        let driver = DisplayRelay(ports.first.first.first, links.first, events.first)
        var display = LayerDisplay(links.second, size: grant.mode.size)
        let incoming = events.second

        await withDiscardingTaskGroup { tasks in
            tasks.addTask { await driver.listen() }
            tasks.addTask { await timer.listen() }
            tasks.addTask { await seat.listen() }
            tasks.addTask { await back.listen() }
            tasks.addTask { await front.listen() }
            await serve(grant, incoming, &display)
            tasks.cancelAll()
        }
    }

    private static func serve(
        _ grant: borrowing DesktopGrant, _ events: borrowing Receiver<LayerSession.Event>,
        _ display: inout LayerDisplay
    ) async {
        guard let wallpaper = try? await grant.root.receive(),
            wallpaper.pages.byteCount == grant.mode.pages * PageBuffer.pageByteCount,
            await display.connect()
        else { return }
        var state = DesktopState(grant.mode)
        guard await state.request(.front, grant), await state.request(.back, grant) else { return }
        var announced = false

        while let event = try? await events.receive() {
            let focus = state.manager.focus
            let previous = state.manager.animating
            var paint = true
            var tick = false
            switch event.first {
            case .closed, .client: return
            case .window(let owner, let config):
                state.receive(owner, config, consume event.second)
            case .display(let life):
                if life <= display.life { continue }
                guard await display.connect() else { return }
            case .pulse:
                tick = true
                state.manager.advance(Double(grant.now()) / Double(grant.frequency))
            case .input(let packet):
                paint = await state.input(packet, display.output, grant)
            }

            guard await state.request(.front, grant), await state.request(.back, grant) else { return }
            if focus != state.manager.focus { state.resetKeys() }
            if state.manager.finished { return }

            if paint {
                guard await display.desktop(state, wallpaper.pages) else { return }
                if !announced && state.manager[.back].ready && state.manager[.front].ready {
                    announced = true
                    await grant.console.write("both windows visible")
                }
                if grant.testing && (!tick || previous != state.manager.animating) {
                    await report(state.manager, display.life, grant.console)
                }
            }

            if state.manager.animating {
                if state.cadence == nil || tick {
                    let now = grant.now()
                    if state.cadence == nil {
                        state.cadence = try? FrameCadence(start: now, frequency: grant.frequency, rate: 60)
                    }
                    guard var cadence = state.cadence, (try? cadence.advance(after: now)) != nil,
                        (try? await grant.deadlines.send(cadence.wake)) != nil
                    else { return }
                    state.cadence = cadence
                }
            } else if tick {
                state.cadence = nil
            }
        }
    }

    private static func report(_ manager: WindowManager, _ life: Int, _ console: borrowing Console) async {
        let front = manager[.front].frame
        let back = manager[.back]
        let box = back.frame
        let mode = back.closed ? 3 : (back.animating ? 2 : (back.minimized ? 1 : 0))
        let focus = manager.focus?.rawValue ?? -1
        await console.write(
            "scene \(life) focus \(focus) system \(box.x) \(box.y) \(box.width) \(box.height) mode \(mode) "
                + "terminal \(front.width) \(front.x) \(front.y)"
        )
    }
}
