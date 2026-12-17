import Foundation
import SomeGraphics
import Testing

struct MotionTests {
    @Test func allThreeRegimesMatchClosedForms() throws {
        for decay in [3.0, 10.0, 13.0] {
            let spring = try Spring(mass: 2, stiffness: 200, damping: 4 * decay)
            for t in [0.00001, 0.1, 0.9, 3.0, 12.0] {
                let w = sqrt(abs(100 - decay * decay))
                let c = decay == 10 ? 1 : (decay < 10 ? cos(w * t) : cosh(w * t))
                let s = decay == 10 ? t : (decay < 10 ? sin(w * t) : sinh(w * t)) / w
                let envelope = exp(-decay * t)
                let expected = 12 + envelope * (-8 * c + (3 - 8 * decay) * s)
                let speed = envelope * (3 * c + (800 - 3 * decay) * s)
                let state = try spring.sample(from: .init(4, velocity: 3), to: 12, elapsed: t)
                #expect(abs(state.position - expected) < 1e-10)
                #expect(abs(state.velocity - speed) < 1e-10)
            }
        }
    }

    @Test func nearCriticalIsContinuousAndLongPausesAreFinite() throws {
        for damping in [19.999999999, 20, 20.000000001] {
            let spring = try Spring(mass: 1, stiffness: 100, damping: damping)
            let state = try spring.sample(from: .init(0), to: 1, elapsed: 0.1)
            #expect(abs(state.position - (1 - 2 / exp(1.0))) < 1e-9)
            #expect(abs(state.velocity - 10 / exp(1.0)) < 1e-9)
            #expect(try spring.sample(from: .init(1), to: 2, elapsed: .greatestFiniteMagnitude) == .init(2))
        }

        #expect(throws: GraphicsError.invalidGeometry) { try Spring(mass: 1, stiffness: 10, damping: -1) }
        #expect(throws: GraphicsError.invalidGeometry) { try Spring(mass: 0, stiffness: 10, damping: 1) }
        #expect(throws: GraphicsError.invalidGeometry) {
            try Spring().sample(from: .init(0), to: .nan, elapsed: 1)
        }
    }

    @Test func sampleRateAndDroppedFramesDoNotChangeTheTrajectory() throws {
        var motion = try Motion(at: Point(0, 0), time: 0)
        try motion.move(to: Point(100, 50), at: 0)
        let reference = try (1...30).map { try motion.sample(at: Double($0) / 30) }

        for rate in [30, 60, 90, 120] {
            var next = try Motion(at: Point(0, 0), time: 0)
            try next.move(to: Point(100, 50), at: 0)

            for i in 1...rate {
                if (8...12).contains(i) { continue }
                let state = try next.sample(at: Double(i) / Double(rate))
                if i % (rate / 30) == 0 {
                    let expected = reference[i / (rate / 30) - 1]
                    #expect(state.position == expected.position)
                    #expect(state.velocity == expected.velocity)
                }
            }
        }
    }

    @Test func reversalKeepsBothDerivatives() throws {
        var motion = try Motion(at: Point(0, 0), time: 5)
        try motion.move(to: Point(100, -50), at: 5)
        let before = try motion.sample(at: 5.135)
        try motion.move(to: Point(-30, 20), at: 5.135)
        let after = try motion.sample(at: 5.135)
        #expect(after.position == before.position)
        #expect(after.velocity == before.velocity)
        #expect(after.velocity.x > 0)

        #expect(throws: GraphicsError.invalidGeometry) { try motion.move(to: Point(0, 0), at: 5.1) }
        #expect(motion.target == Point(-30, 20))
        #expect(try motion.sample(at: 20).settled)
    }

    @Test func captureTransfersRecentVelocityAndRespectsBoundsAndReducedMotion() throws {
        var motion = try Motion(at: Point(0, 0), time: 0, bounds: Rect(0, 0, 100, 100))
        try motion.drag(to: Point(10, 5), at: 1)
        try motion.drag(to: Point(30, 10), at: 1.05)
        #expect(try motion.sample(at: 1.06).position == Point(30, 10))
        try motion.release(to: Point(130, 10), at: 1.06)
        #expect(try motion.sample(at: 1.06).velocity == Point(400, 100))
        #expect(try motion.sample(at: 1.4).position.x <= 100)
        try motion.move(to: Point(-50, 25), at: 1.5, reduced: true)
        let final = try motion.sample(at: 1.5)
        #expect(final.position == Point(0, 25))
        #expect(final.velocity == Point(0, 0))
        #expect(final.settled)
    }

    @Test func absoluteDeadlinesSkipMissedSlots() throws {
        var cadence = try FrameCadence(start: 1000, frequency: 60_000, rate: 60)
        #expect(cadence.target == 2000)
        #expect(try cadence.advance(after: 1999) == 0)
        #expect(cadence.wake == 2000)
        #expect(try cadence.advance(after: 12_500) == 10)
        #expect(cadence.wake == 13_000)
        #expect(try cadence.advance(after: 14_000) == 0)
        #expect(throws: GraphicsError.invalidLayout) { try cadence.advance(after: UInt64.max) }
        #expect(throws: GraphicsError.invalidLayout) { try FrameCadence(start: .max, frequency: 60, rate: 60) }
        #expect(throws: GraphicsError.invalidLayout) { try FrameCadence(start: 0, frequency: 10, rate: 0) }
    }

    @Test func overshootAtTheGeometryLimitCannotStopTheOtherClient() throws {
        var scene = LayerScene()
        var tracks = LayerMotion()
        let id = LayerID(.back, 0)
        let layer = Layer(at: Point(65_435, 0), size: Size(1, 1))
        try scene.commit(.init(.init(id, layer)), by: .back)
        try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)
        try tracks.move(id, by: .back, to: Point(100, 0), at: 1, in: scene)
        try tracks.move(LayerID(.front, 0), by: .front, to: Point(92, 38), at: 1, in: scene)
        try tracks.advance(at: 1.3, in: &scene)
        #expect(try scene.placement(id, by: .back).transform.tx == 100)
        #expect(!tracks.moving(.back))
        #expect(tracks.moving(.front))
    }

    @Test func onlyTheGrantCanScheduleItsLayer() throws {
        var scene = LayerScene()
        var tracks = LayerMotion()
        let id = LayerID(.front, 0)
        try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)
        #expect(throws: GraphicsError.invalidGeometry) {
            try tracks.move(id, by: .back, to: Point(12, 3), at: 1, in: scene)
        }
        #expect(!tracks.active)
        try tracks.move(id, by: .front, to: Point(92, 38), at: 1, in: scene)
        try tracks.advance(at: 1.1, in: &scene)
        let transform = try scene.placement(id, by: .front).transform
        #expect(transform.tx > 0 && transform.ty > 0)
        try tracks.advance(at: 4, in: &scene)
        #expect(!tracks.active)
        #expect(try scene.placement(id, by: .front).transform.tx == 92)
    }
}
