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

    // Only keys pressed since this client received focus may repeat or lift here.
    private var held = [Bool](repeating: false, count: 256)

    private mutating func clearKeys() {
        held = [Bool](repeating: false, count: held.count)
    }

    mutating func disconnect(_ owner: LayerID.Owner) {
        if router.focus == owner { clearKeys() }
        router.disconnect(owner)
        if owner == .back { back = nil } else { front = nil }
    }

    /// A primary press stops free motion in the same serialized step as picking.
    mutating func accept(_ packet: SeatPacket, _ output: LayerOutput?, _ motion: inout FrameLoop) {
        switch packet {
        case .reset(let source, let time):
            if source == .keyboard {
                modifiers = 0
                clearKeys()
                send(.cancel(source, time), to: router.focus)
            } else {
                let previous = router.reset()
                send(.cancel(source, time), to: previous)
                cursor = Point(320, 240)
            }
        case .key(let code, let value, let text, let mask, let time):
            modifiers = mask
            let index = Int(code)
            guard held.indices.contains(index), value == 1 || held[index] else { return }
            held[index] = value != 0
            let focus = router.focus
            send(.key(code, value, mask, time), to: focus)
            if let text { send(.text(text, time), to: focus) }
        case .pointer(let source, let sample, let time):
            cursor = sample.pixel
            let old = router.focus
            guard let owner = router.route(sample, hit: output?.hit(sample.pixel)), let output else { return }
            if old != router.focus {
                clearKeys()
                send(.cancel(.keyboard, time), to: old)
            }
            if sample.buttons & sample.changed & 1 != 0 { motion.hold(owner) }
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
