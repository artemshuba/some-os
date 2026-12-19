import Screen
import SomeGraphics
import someOS

/// Serialized with presentation. The output history is only inspected after the fence returns.
struct LayerSeat: ~Copyable {
    var back: Sender<SceneEvent>?
    var front: Sender<SceneEvent>?
    private(set) var cursor: Point?
    private var router = PointerRouter()
    private var modifiers: UInt8 = 0

    mutating func disconnect(_ owner: LayerID.Owner) {
        router.disconnect(owner)
        if owner == .back { back = nil } else { front = nil }
    }

    mutating func accept(_ packet: SeatPacket, _ output: LayerOutput?) {
        switch packet {
        case .reset(let source, let time):
            if source == .keyboard {
                modifiers = 0
                send(.cancel(source, time), to: router.focus)
            } else {
                let previous = router.reset()
                send(.cancel(source, time), to: previous)
                cursor = Point(320, 240)
            }
        case .key(let code, let value, let text, let mask, let time):
            modifiers = mask
            let focus = router.focus
            send(.key(code, value, mask, time), to: focus)
            if let text { send(.text(text, time), to: focus) }
        case .pointer(let source, let sample, let time):
            cursor = sample.pixel
            let old = router.focus
            guard let owner = router.route(sample, hit: output?.hit(sample.pixel)), let output else { return }
            if old != router.focus { send(.cancel(.keyboard, time), to: old) }
            let translation = output.translation(LayerID(owner, 0)) ?? Point(0, 0)
            send(.pointer(source, sample, output.logical(sample.pixel), translation, modifiers, time), to: owner)
        }
    }

    private mutating func send(_ event: SceneEvent, to owner: LayerID.Owner?) {
        guard let owner else { return }
        let sent = owner == .back ? back?.offer(event) : front?.offer(event)
        if sent != true { disconnect(owner) }
    }
}
