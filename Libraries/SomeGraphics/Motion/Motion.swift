/// Two axes share one event time. The anchor changes only on input, never during sampling.
public struct Motion {
    /// Visual state, with velocity in points per second.
    public struct State {
        public let position: Point
        public let velocity: Point
        public let settled: Bool
    }

    /// Model destination. During capture this follows the pointer directly.
    public private(set) var target: Point

    /// Most recent accepted input time in seconds.
    public private(set) var event: Double

    /// A captured motion has no scheduled frames.
    public private(set) var captured = false

    private let bounds: Rect
    private let spring: Spring
    private var anchor: Point
    private var velocity = Point(0, 0)

    public init(
        at position: Point, time: Double, bounds: Rect = Rect(-4096, -4096, 8192, 8192), spring: Spring = Spring()
    ) throws(GraphicsError) {
        guard position.isValid, time.isFinite, time >= 0, bounds.isValid, !bounds.isEmpty else {
            throw .invalidGeometry
        }

        self.bounds = bounds
        self.spring = spring
        anchor = Self.clamp(position, to: bounds)
        target = anchor
        event = time
    }

    /// Sample the old trajectory exactly at the input, preserving both position and derivative.
    public mutating func move(to destination: Point, at time: Double, reduced: Bool = false) throws(GraphicsError) {
        guard destination.isValid else { throw .invalidGeometry }
        let current = try sample(at: time)
        target = Self.clamp(destination, to: bounds)
        anchor = reduced ? target : current.position
        velocity = reduced ? Point(0, 0) : current.velocity
        event = time
        captured = false
    }

    /// During drag use the observed displacement and event interval, independent of display refresh.
    public mutating func drag(to point: Point, at time: Double) throws(GraphicsError) {
        guard time.isFinite, time >= event, point.isValid else { throw .invalidGeometry }
        let next = Self.clamp(point, to: bounds)
        let dt = time - event

        func rate(_ distance: Float) -> Double {
            guard dt > 0, captured else { return 0 }
            return max(-65_536, min(65_536, Double(distance) / dt))
        }

        let x = Spring.State(Double(next.x), velocity: rate(next.x - anchor.x))
        let y = Spring.State(Double(next.y), velocity: rate(next.y - anchor.y))
        velocity = Point(Self.speed(x, bounds.origin.x, bounds.right), Self.speed(y, bounds.origin.y, bounds.bottom))
        anchor = next
        target = next
        event = time
        captured = true
    }

    /// Release with the last measured speed. A stationary hold erases stale drag velocity.
    public mutating func release(to destination: Point, at time: Double, reduced: Bool = false) throws(GraphicsError) {
        guard captured else { throw .invalidGeometry }
        var next = self
        if time - event > 0.1 { next.velocity = Point(0, 0) }
        try next.move(to: destination, at: time, reduced: reduced)
        self = next
    }

    /// Clamp contact and remove the outward component of speed. Rest is exact on both axes.
    public func sample(at time: Double) throws(GraphicsError) -> State {
        guard time.isFinite, time >= event else { throw .invalidGeometry }
        if captured { return State(position: anchor, velocity: velocity, settled: false) }

        let x = try spring.sample(
            from: .init(Double(anchor.x), velocity: Double(velocity.x)), to: Double(target.x), elapsed: time - event)
        let y = try spring.sample(
            from: .init(Double(anchor.y), velocity: Double(velocity.y)), to: Double(target.y), elapsed: time - event)

        // Test the unconstrained energy. A brief contact with a boundary is not a settled trajectory.
        let done = spring.isAtRest(x, target: Double(target.x)) && spring.isAtRest(y, target: Double(target.y))
        if done { return State(position: target, velocity: Point(0, 0), settled: true) }

        let position = Self.clamp(Point(Float(x.position), Float(y.position)), to: bounds)
        let vx = Self.speed(x, bounds.origin.x, bounds.right)
        let vy = Self.speed(y, bounds.origin.y, bounds.bottom)
        return State(position: position, velocity: Point(vx, vy), settled: false)
    }

    private static func clamp(_ point: Point, to bounds: Rect) -> Point {
        Point(
            max(bounds.origin.x, min(point.x, bounds.right)),
            max(bounds.origin.y, min(point.y, bounds.bottom)))
    }

    private static func speed(_ state: Spring.State, _ low: Float, _ high: Float) -> Float {
        if state.position < Double(low) || state.position > Double(high) { return 0 }
        if state.position == Double(low) { return max(0, Float(state.velocity)) }
        if state.position == Double(high) { return min(0, Float(state.velocity)) }
        return Float(state.velocity)
    }
}
