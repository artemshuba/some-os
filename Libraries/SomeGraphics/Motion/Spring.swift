/// Closed-form damped oscillator. Time is in seconds, displacement in points and speed in points/s.
public struct Spring {
    /// A position and its derivative at the same instant.
    public struct State: Equatable {
        public let position: Double
        public let velocity: Double

        public init(_ position: Double, velocity: Double = 0) {
            self.position = position
            self.velocity = velocity
        }
    }

    /// The remaining motion must stay below both limits before snapping to the goal.
    public static let positionTolerance = 0.05
    public static let speedTolerance = 0.5

    private let stiffness: Double
    private let decay: Double

    /// A slightly underdamped UI spring with unit mass.
    public init() {
        stiffness = 225
        decay = 11
    }

    /// Normalize by mass and bound the angular frequency and exponential decay.
    public init(mass: Double, stiffness: Double, damping: Double) throws(GraphicsError) {
        let k = stiffness / mass
        let a = damping / mass / 2
        guard mass > 0, mass.isFinite, (1...40_000).contains(k), (0.25...200).contains(a) else {
            throw .invalidGeometry
        }

        self.stiffness = k
        decay = a
    }

    /// Evaluate from the original anchor. No intermediate frame changes a subsequent sample.
    public func sample(from start: State, to target: Double, elapsed: Double) throws(GraphicsError) -> State {
        guard elapsed >= 0, elapsed.isFinite, abs(start.position) <= 65_536, abs(target) <= 65_536,
            abs(start.velocity) <= Double(Float.greatestFiniteMagnitude)
        else { throw .invalidGeometry }
        if elapsed == 0 { return start }

        let (c, s) = coefficients(elapsed)
        let x = start.position - target
        let displacement = (c + decay * s) * x + s * start.velocity
        let velocity = (c - decay * s) * start.velocity - stiffness * s * x

        return State(target + displacement, velocity: velocity)
    }

    /// Mechanical energy only decreases. Its two bounds prevent a false stop at a turning point.
    public func isAtRest(_ state: State, target: Double) -> Bool {
        let x = state.position - target
        let energy = stiffness * x * x + state.velocity * state.velocity

        let limit = stiffness * Self.positionTolerance * Self.positionTolerance
        return energy <= min(limit, Self.speedTolerance * Self.speedTolerance)
    }

    /// Damped cosine and damped sine divided by frequency, continued across the double root.
    private func coefficients(_ t: Double) -> (Double, Double) {
        let d = decay * decay - stiffness
        // The freestanding runtime exposes sqrtf. Two Newton steps recover Double precision.
        let magnitude = abs(d)
        var root = Double(Float(magnitude).squareRoot())
        if root > 0 {
            root = (root + magnitude / root) / 2
            root = (root + magnitude / root) / 2
        }

        if d > 0 && root * t >= 0.01 {
            let fast = decay + root
            let slow = stiffness / fast
            let a = Self.attenuation(slow * t)
            let b = Self.attenuation(fast * t)
            return ((a + b) / 2, (a - b) / (2 * root))
        }

        let envelope = Self.attenuation(decay * t)
        if envelope == 0 { return (0, 0) }

        if root * t < 0.01 {
            let q = d * t * t
            let c = 1 + q * (0.5 + q * (1.0 / 24 + q / 720))
            let s = 1 + q * (1.0 / 6 + q * (1.0 / 120 + q / 5040))
            return (envelope * c, envelope * t * s)
        }

        let (cosine, sine) = Self.circular(root * t)
        return (envelope * cosine, envelope * sine / root)
    }

    /// exp(-x) on a short interval, then repeated squaring. Beyond 64 the residue is negligible.
    private static func attenuation(_ x: Double) -> Double {
        if x >= 64 { return 0 }
        var reduced = x
        var halves = 0

        while reduced > 0.25 {
            reduced *= 0.5
            halves += 1
        }

        var sum = 1.0
        for i in 0..<14 {
            sum = 1 - reduced * sum / Double(14 - i)
        }

        for _ in 0..<halves {
            sum *= sum
        }

        return sum
    }

    /// Reduce to within π/4 of a quadrant. The nonzero envelope bounds the angle below 51,200.
    private static func circular(_ angle: Double) -> (Double, Double) {
        let quarter = Double.pi / 2
        let quadrant = Int(angle / quarter + 0.5)
        let x = angle - Double(quadrant) * quarter
        let square = x * x
        var cosine = 1.0
        var sine = 1.0

        for i in 0..<9 {
            let n = Double(18 - 2 * i)
            cosine = 1 - square * cosine / (n * (n - 1))
            sine = 1 - square * sine / (n * (n + 1))
        }

        switch quadrant % 4 {
        case 0: return (cosine, x * sine)
        case 1: return (-x * sine, cosine)
        case 2: return (-cosine, -x * sine)
        default: return (x * sine, -cosine)
        }
    }
}
