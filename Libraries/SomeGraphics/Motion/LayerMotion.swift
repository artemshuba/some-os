/// One retained translation per grant. Each sample updates the two matrix entries atomically.
public struct LayerMotion {
    private struct Track {
        let id: LayerID
        var motion: Motion
    }

    private let bounds: Rect
    private var tracks: [Track?] = [nil, nil]

    /// Whether a wake is needed to advance the scene.
    public var active: Bool { moving(.back) || moving(.front) }

    /// The translation limits apply through capture, release and subsequent overshoot.
    public init(bounds: Rect = Rect(-4096, -4096, 8192, 8192)) {
        self.bounds = bounds
    }

    /// Currently scheduled motion of the client.
    public func moving(_ owner: LayerID.Owner) -> Bool {
        tracks[owner.rawValue]?.motion.captured == false
    }

    /// A successful replacement commit or departure retires that client's animation.
    public mutating func cancel(_ owner: LayerID.Owner) {
        tracks[owner.rawValue] = nil
    }

    /// Retarget from the event instant, even if it falls between display samples.
    public mutating func move(
        _ id: LayerID, by owner: LayerID.Owner, to destination: Point, at time: Double, in scene: LayerScene,
        reduced: Bool = false
    ) throws(GraphicsError) {
        guard let layer = try? scene.placement(id, by: owner) else { throw .invalidGeometry }
        let start = Point(layer.transform.tx, layer.transform.ty)
        guard start.x >= bounds.origin.x, start.x <= bounds.right,
            start.y >= bounds.origin.y, start.y <= bounds.bottom
        else { throw .invalidGeometry }

        var motion: Motion

        if let track = tracks[owner.rawValue], track.id == id {
            motion = track.motion
        } else {
            motion = try Motion(at: start, time: time, bounds: bounds)
        }

        if motion.captured {
            try motion.release(to: destination, at: time, reduced: reduced)
        } else {
            try motion.move(to: destination, at: time, reduced: reduced)
        }
        var candidate = scene
        try Self.apply(motion.target, to: id, in: &candidate)
        tracks[owner.rawValue] = Track(id: id, motion: motion)
    }

    /// Capture the current translation, then follow logical pointer deltas without easing.
    public mutating func drag(
        _ id: LayerID, by owner: LayerID.Owner, to offset: Point, at time: Double, in scene: inout LayerScene
    ) throws(GraphicsError) {
        guard let layer = try? scene.placement(id, by: owner) else { throw .invalidGeometry }
        var motion: Motion

        if let track = tracks[owner.rawValue], track.id == id {
            motion = track.motion
        } else {
            motion = try Motion(at: Point(layer.transform.tx, layer.transform.ty), time: time, bounds: bounds)
        }

        try motion.drag(to: offset, at: time)
        try Self.apply(motion.target, to: id, in: &scene)
        tracks[owner.rawValue] = Track(id: id, motion: motion)
    }

    /// Use the same timestamp for every active layer. A failed sample publishes no partial change.
    public mutating func advance(at time: Double, in scene: inout LayerScene) throws(GraphicsError) {
        var next = scene
        var remaining = tracks

        for i in tracks.indices {
            guard let track = tracks[i], !track.motion.captured else { continue }
            let sample = try track.motion.sample(at: time)
            do {
                try Self.apply(sample.position, to: track.id, in: &next)
                if sample.settled { remaining[i] = nil }
            } catch {
                // A legal goal near the coordinate limit may have an unrepresentable overshoot.
                // Finish at the validated endpoint without disturbing another owner's animation.
                try Self.apply(track.motion.target, to: track.id, in: &next)
                remaining[i] = nil
            }
        }

        scene = next
        tracks = remaining
    }

    private static func apply(_ offset: Point, to id: LayerID, in scene: inout LayerScene) throws(GraphicsError) {
        guard var layer = try? scene.placement(id, by: id.owner) else { throw .invalidGeometry }
        let m = layer.transform
        layer.transform = AffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: offset.x, ty: offset.y)
        guard (try? scene.commit(.init(.init(id, layer)), by: id.owner)) != nil else { throw .invalidGeometry }
    }
}
