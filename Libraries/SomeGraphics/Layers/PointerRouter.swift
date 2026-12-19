/// Capture and keyboard focus are independent of pointer hover.
public struct PointerRouter {
    public private(set) var focus: LayerID.Owner? = .front
    public private(set) var capture: LayerID.Owner?
    private var live = [true, true]
    private var buttons: UInt8 = 0

    public init() {}

    /// A press outside all clients or a departed owner stays unclaimed until release.
    public mutating func route(_ sample: PointerSample, hit: LayerID.Owner?) -> LayerID.Owner? {
        let target = hit.flatMap { live[$0.rawValue] ? $0 : nil }
        if buttons == 0 && sample.buttons != 0 {
            capture = target
            if let target { focus = target }
        }
        let recipient = buttons == 0 && sample.buttons == 0 ? target : capture
        buttons = sample.buttons
        if buttons == 0 { capture = nil }
        return recipient
    }

    /// A fresh device cannot complete a gesture from a previous life.
    public mutating func reset() -> LayerID.Owner? {
        let previous = capture
        capture = nil
        buttons = 0
        return previous
    }

    /// Retain the physical mask to suppress orphaned movement and releases.
    public mutating func disconnect(_ owner: LayerID.Owner) {
        live[owner.rawValue] = false
        if capture == owner { capture = nil }
        if focus == owner {
            let peer: LayerID.Owner = owner == .front ? .back : .front
            focus = live[peer.rawValue] ? peer : nil
        }
    }
}
