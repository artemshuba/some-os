/// Outer edges in device pixels. Two columns of border on each side and a 28-pixel title.
public struct WindowFrame: BitwiseCopyable, Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var contentWidth: Int { width - 4 }
    public var contentHeight: Int { height - 30 }

    /// Reject untrusted extents before multiplying them.
    public var contentBytes: Int? {
        guard (228...620).contains(width), (150...390).contains(height) else { return nil }
        return contentWidth * contentHeight * 4
    }

    func contains(_ px: Int, _ py: Int) -> Bool {
        px >= x && px < x + width && py >= y && py < y + height
    }

    func towards(_ other: Self, by fraction: Float) -> Self {
        func interpolate(_ a: Int, _ b: Int) -> Int {
            a + Int((Float(b - a) * fraction).rounded())
        }
        return Self(
            interpolate(x, other.x), interpolate(y, other.y),
            interpolate(width, other.width), interpolate(height, other.height))
    }
}

/// Exactly one paint in flight. Moving a window preserves the pending size negotiation.
public struct WindowRecord {
    public fileprivate(set) var frame: WindowFrame
    public fileprivate(set) var desired: WindowFrame
    public private(set) var ready = false
    public private(set) var closed = false
    public private(set) var minimized = false
    public var animating: Bool { spring != nil }
    public var visible: Bool { ready && !closed && (!minimized || animating) }
    public private(set) var maximized = false

    /// A drag must start and finish in the same coordinate system. A second click may
    /// already have requested restoration while the larger surface is still on its way.
    var canDrag: Bool { !maximized && normal == nil && !(busy && pendingMaximized) }
    public var busy: Bool { pending != nil }
    public var needsPaint: Bool { !closed && (!ready || desired != frame || maximized != (normal != nil)) }

    private var normal: WindowFrame?
    private var pending: WindowFrame?
    private var pendingMaximized = false
    private var serial = 0
    private var fraction: Float = 0
    private var spring: Motion?

    init(_ initial: WindowFrame) {
        frame = initial
        desired = initial
    }

    public func placement(_ owner: LayerID.Owner) -> WindowFrame {
        frame.towards(WindowManager.tab(owner), by: fraction)
    }

    /// The serial belongs to a private channel, independent of the other client's serials.
    public mutating func begin() -> Int? {
        guard !closed, pending == nil, serial < Int.max else { return nil }
        serial += 1
        pending = desired
        pendingMaximized = normal != nil
        return serial
    }

    public mutating func commit(_ ticket: Int, _ width: Int, _ height: Int, bytes: Int, pageSize: Int) -> Bool {
        guard !closed, let pending, ticket == serial, let size = pending.contentBytes,
            width == pending.contentWidth, height == pending.contentHeight,
            pageSize > 0, bytes > 0, bytes % pageSize == 0, (bytes - 1) / pageSize == (size - 1) / pageSize
        else { return false }

        self.pending = nil
        frame = pending
        maximized = pendingMaximized
        ready = true
        return true
    }

    mutating func move(x: Int, y: Int) {
        frame.x = min(630 - frame.width, max(10, x))
        frame.y = min(428 - frame.height, max(38, y))
        desired.x = min(630 - desired.width, frame.x)
        desired.y = min(428 - desired.height, frame.y)
        if var next = pending {
            next.x = min(630 - next.width, frame.x)
            next.y = min(428 - next.height, frame.y)
            pending = next
        }
    }

    mutating func resize(width: Int, height: Int) {
        desired.width = min(630 - desired.x, max(228, width))
        desired.height = min(428 - desired.y, max(150, height))
    }

    mutating func maximize() {
        if let prior = normal {
            desired = prior
            normal = nil
        } else {
            normal = desired
            desired = WindowFrame(10, 38, 620, 390)
        }
    }

    mutating func minimize(_ hidden: Bool, at time: Double) {
        guard !closed, minimized != hidden else { return }
        var curve = spring
        if curve == nil {
            curve = try? Motion(at: Point(fraction, 0), time: time, bounds: Rect(-1, -1, 3, 2))
        }
        guard var curve, (try? curve.move(to: Point(hidden ? 1 : 0, 0), at: time)) != nil else { return }
        minimized = hidden
        spring = curve
    }

    mutating func advance(_ time: Double) {
        guard let spring, let sample = try? spring.sample(at: time) else { return }
        fraction = min(1, max(0, sample.position.x))
        if sample.settled {
            fraction = minimized ? 1 : 0
            self.spring = nil
        }
    }

    mutating func close() {
        pending = nil
        spring = nil
        closed = true
    }
}
