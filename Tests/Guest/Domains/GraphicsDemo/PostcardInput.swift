import Screen
import SomeGraphics
import someOS

extension PostcardClient {
    /// Drag from the displayed translation at press time, even while a spring is moving.
    static func interact(_ grant: borrowing PostcardGrant) async {
        let index = grant.owner.rawValue
        var anchor: Point?
        var origin = Point(0, 0)
        var dragged = false
        var away = false
        await grant.console.write("interactive \(index)")

        while let event = try? await grant.events?.receive() {
            switch event {
            case .cancel(let source, _):
                if source != .keyboard { anchor = nil }
                await grant.console.write("cancel \(index) source \(source.rawValue)")
            case .key(let code, let value, let modifiers, _):
                await grant.console.write("key \(index) \(code) \(value) mods \(modifiers)")
                if code == InputCode.escape && value == 1 { return }
            case .text(let byte, _):
                await grant.console.write("text \(index) \(byte)")
            case .pointer(_, let sample, let point, let translation, let modifiers, let time):
                let x = Int(sample.pixel.x)
                let y = Int(sample.pixel.y)
                await grant.console.write(
                    "pointer \(index) \(x) \(y) buttons \(sample.buttons) wheel \(sample.wheel) mods \(modifiers)"
                )
                if sample.buttons & 1 != 0 {
                    await grant.console.write(
                        "held \(index) at \(translation.x.bitPattern) \(translation.y.bitPattern)"
                    )
                }
                if sample.changed & sample.buttons & 1 != 0 {
                    origin = translation
                    anchor = point
                    dragged = false
                }
                guard let start = anchor else { continue }
                if point != start || dragged {
                    dragged = true
                    let base = grant.owner == .front ? Point(164, 146) : Point(54, 60)
                    let offset = Point(
                        min(608, max(-288, base.x + origin.x + point.x - start.x)) - base.x,
                        min(448, max(-208, base.y + origin.y + point.y - start.y)) - base.y)
                    let move = LayerRequest(commit: Postcards.placement(grant.owner, offset: offset))
                    guard let reply = try? await exchange(move, grant), reply.first == .shown else { return }
                }
                if sample.buttons & 1 == 0 {
                    anchor = nil
                    if !dragged {
                        away.toggle()
                        let goal = away ? Point(92, 38) : Point(0, 0)
                        let move = LayerRequest(animation: .move(LayerID(grant.owner, 0), goal, time, reduced: false))
                        _ = try? await exchange(move, grant)
                    }
                }
            }
        }
    }
}
