import SomeGraphics
import Testing

struct MotionReviewTests {
    @Test func aStiffSpringCanResumeItsOwnMidFlightState() throws {
        let spring = try Spring(mass: 1, stiffness: 40_000, damping: 0.5)
        var motion = try Motion(at: Point(-4096, 0), time: 0, spring: spring)
        try motion.move(to: Point(4096, 0), at: 0)
        let before = try motion.sample(at: 0.006)

        try motion.move(to: Point(-4096, 0), at: 0.006)
        let after = try motion.sample(at: 0.006)

        #expect(before.velocity.x > 1_000_000)
        #expect(after.velocity == before.velocity)
        #expect(after.position == before.position)
        #expect(try motion.sample(at: 100).settled)
    }

    @Test func capturedLayerNeedsNoFramesWhileWaitingForInput() throws {
        var scene = LayerScene()
        var tracks = LayerMotion()
        let id = LayerID(.front, 0)
        try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)

        try tracks.drag(id, by: .front, to: Point(0, 0), at: 1, in: &scene)
        try tracks.drag(id, by: .front, to: Point(10, 0), at: 1.05, in: &scene)

        #expect(!tracks.active)
        #expect(!tracks.moving(.front))
        #expect(try scene.placement(id, by: .front).transform.tx == 10)

        // Release toward the origin. Positive drag velocity still carries the layer to the right.
        try tracks.move(id, by: .front, to: Point(0, 0), at: 1.06, in: scene)
        try tracks.advance(at: 1.07, in: &scene)

        #expect(tracks.active)
        #expect(try scene.placement(id, by: .front).transform.tx > 10)
    }

    @Test func releasingAtTheEdgeDiscardsOnlyOutwardVelocity() throws {
        var motion = try Motion(at: Point(0, 0), time: 0, bounds: Rect(0, 0, 100, 100))
        try motion.drag(to: Point(0, 0), at: 1)
        try motion.drag(to: Point(100, 10), at: 1.05)

        try motion.release(to: Point(0, 10), at: 1.06)
        let released = try motion.sample(at: 1.06)
        let later = try motion.sample(at: 1.08)

        #expect(released.velocity == Point(0, 200))
        #expect(later.position.x < 100)
        #expect(later.position.y > 10)
    }
}
