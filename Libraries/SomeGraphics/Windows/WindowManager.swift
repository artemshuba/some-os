/// Two private grants. The front grant starts with focus. Either can subsequently be on top.
public struct WindowManager {
    public typealias Owner = LayerID.Owner

    public private(set) var focus: Owner? = .front
    public private(set) var top: Owner = .front
    public private(set) var cursor: Point?
    public private(set) var captured: Owner?

    private var windows = [
        WindowRecord(WindowFrame(348, 126, 268, 244)), WindowRecord(WindowFrame(32, 72, 300, 238)),
    ]
    private var anchor = Point(0, 0)
    private var original = WindowFrame(0, 0, 0, 0)
    private var resizing = false

    public init() {}

    public subscript(_ owner: Owner) -> WindowRecord {
        get { windows[owner.rawValue] }
        set { windows[owner.rawValue] = newValue }
    }

    public var finished: Bool { windows.allSatisfy { $0.closed } }
    public var animating: Bool { windows.contains { $0.animating } }

    public static func tab(_ owner: Owner) -> WindowFrame {
        WindowFrame(owner == .front ? 16 : 164, 443, 138, 30)
    }

    public mutating func advance(_ time: Double) {
        for index in windows.indices { windows[index].advance(time) }
    }

    public mutating func resetPointer() {
        captured = nil
        cursor = Point(320, 240)
    }

    public mutating func close(_ owner: Owner) {
        if captured == owner { captured = nil }
        self[owner].close()
        if focus == owner { selectPeer(of: owner) }
    }

    /// The caller picks on the last returned display frame. The task strip stays above all layers.
    public mutating func point(_ sample: PointerSample, hit: Owner?, at time: Double) {
        let pixel = sample.pixel
        cursor = pixel
        let x = Int(pixel.x)
        let y = Int(pixel.y)
        if let owner = captured {
            let dx = x - Int(anchor.x)
            let dy = y - Int(anchor.y)
            if resizing {
                self[owner].resize(width: original.width + dx, height: original.height + dy)
            } else {
                self[owner].move(x: original.x + dx, y: original.y + dy)
            }
            if sample.buttons & 1 == 0 { captured = nil }
            return
        }

        guard sample.changed & sample.buttons & 1 != 0 else { return }
        for owner in [Owner.front, .back] where Self.tab(owner).contains(x, y) {
            guard !self[owner].closed else { return }
            if focus == owner && !self[owner].minimized {
                hide(owner, time)
            } else {
                activate(owner, time)
            }
            return
        }

        guard let owner = hit, self[owner].visible else { return }
        let wasMoving = self[owner].animating
        activate(owner, time)
        if wasMoving { return }

        let box = self[owner].frame
        let right = box.x + box.width - x
        let bottom = box.y + box.height - y
        if y < box.y + 28 {
            if right <= 26 {
                close(owner)
                return
            }
            if right <= 52 {
                self[owner].maximize()
                return
            }
            if right <= 78 {
                hide(owner, time)
                return
            }
            resizing = false
        } else if right <= 16 && bottom <= 16 {
            resizing = true
        } else {
            return
        }
        guard !self[owner].maximized else { return }
        captured = owner
        anchor = pixel
        original = box
    }

    /// One root per window. Never expose a proposed extent before its pixels arrive.
    public func scene() throws(LayerScene.Refusal) -> LayerScene {
        var scene = LayerScene()
        for owner in [Owner.front, .back] where self[owner].visible {
            let box = self[owner].placement(owner)
            let layer = Layer(
                at: Point(Float(box.x), Float(box.y)), size: Size(Float(box.width), Float(box.height)),
                order: owner == top ? 1 : 0, content: owner)
            try scene.commit(.init(.init(LayerID(owner, 0), layer)), by: owner, replacingImage: true)
        }
        return scene
    }

    private mutating func activate(_ owner: Owner, _ time: Double) {
        self[owner].minimize(false, at: time)
        top = owner
        focus = owner
    }

    private mutating func hide(_ owner: Owner, _ time: Double) {
        self[owner].minimize(true, at: time)
        selectPeer(of: owner)
    }

    private mutating func selectPeer(of owner: Owner) {
        let peer: Owner = owner == .front ? .back : .front
        focus = self[peer].closed || self[peer].minimized ? nil : peer
        if focus != nil { top = peer }
    }
}
