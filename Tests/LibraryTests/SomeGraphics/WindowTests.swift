import SomeGraphics
import Testing

struct WindowTests {
    private func ready() throws -> WindowManager {
        var manager = WindowManager()
        for owner in [LayerID.Owner.back, .front] {
            let frame = manager[owner].frame
            let ticket = manager[owner].begin()
            let serial = try #require(ticket)
            let count = try #require(frame.contentBytes)
            let accepted = manager[owner].commit(
                serial, frame.contentWidth, frame.contentHeight, bytes: (count + 4095) / 4096 * 4096, pageSize: 4096)
            #expect(accepted)
        }
        return manager
    }

    private func press(_ x: Int, _ y: Int) throws -> PointerSample {
        var decoder = PointerDecoder(.relative)
        var samples: [PointerSample] = []
        _ = decoder.receive(2, 0, Int32(x - 320), into: &samples)
        _ = decoder.receive(2, 1, Int32(y - 240), into: &samples)
        _ = decoder.receive(1, 272, 1, into: &samples)
        _ = decoder.receive(0, 0, 0, into: &samples)
        return try #require(samples.first)
    }

    @Test func resizeRequiresMatchingStorage() throws {
        var manager = try ready()
        let old = manager[.back].frame
        manager.point(try press(603, 367), hit: .back, at: 1)
        manager.point(try press(616, 386), hit: nil, at: 2)
        let config = manager[.back].desired
        #expect(config.width == old.width + 13)
        #expect(config.height == old.height + 19)
        let ticket = manager[.back].begin()
        let serial = try #require(ticket)
        let w = config.contentWidth
        let h = config.contentHeight
        let bytes = (w * h * 4 + 4095) / 4096 * 4096
        var record = manager[.back]
        let concurrent = record.begin()
        #expect(concurrent == nil)
        let stale = record.commit(serial - 1, w, h, bytes: bytes, pageSize: 4096)
        let wrongSize = record.commit(serial, w - 1, h, bytes: bytes, pageSize: 4096)
        let short = record.commit(serial, w, h, bytes: bytes - 4096, pageSize: 4096)
        let oversized = record.commit(serial, w, h, bytes: bytes + 4096, pageSize: 4096)
        #expect(!stale && !wrongSize && !short && !oversized)
        #expect(record.frame == old)
        let valid = record.commit(serial, w, h, bytes: bytes, pageSize: 4096)
        #expect(valid)
        #expect(record.frame == config)
        let duplicate = record.commit(serial, w, h, bytes: bytes, pageSize: 4096)
        #expect(!duplicate)
        #expect(WindowFrame(0, 0, Int.max, Int.max).contentBytes == nil)
    }

    @Test func captureAndFocusSurviveLeavingTheWindow() throws {
        var manager = try ready()
        let start = manager[.front].frame
        manager.point(try press(430, 140), hit: .back, at: 1)
        manager.point(try press(20, 10), hit: .front, at: 2)
        #expect(manager.captured == .back)
        #expect(manager.focus == .back && manager.top == .back)
        #expect(manager[.back].frame.x == 10 && manager[.back].frame.y == 38)
        #expect(manager[.front].frame == start)
        manager.resetPointer()
        #expect(manager.captured == nil)
        manager.point(try press(65, 50), hit: .back, at: 3)
        _ = manager[.back].begin()
        manager.close(.back)
        #expect(manager.captured == nil)
        #expect(manager.focus == .front && manager.top == .front)
        #expect(manager[.back].closed && !manager[.back].busy)
        var closed = manager[.back]
        let retired = closed.begin()
        #expect(retired == nil)
    }

    @Test func restoreReversesAVisibleSpring() throws {
        var manager = try ready()
        let original = manager[.front].frame
        manager.point(try press(265, 84), hit: .front, at: 1)
        manager.advance(1.05)
        let partial = manager[.front].placement(.front)
        #expect(manager[.front].animating)
        #expect(manager.focus == .back)
        #expect(partial.height < original.height && partial.height > 30)
        manager.point(try press(42, 456), hit: nil, at: 1.05)
        #expect(manager[.front].placement(.front) == partial)
        #expect(manager.focus == .front && !manager[.front].minimized)
        manager.advance(6)
        #expect(!manager.animating)
        #expect(manager[.front].placement(.front) == original)
    }

    @Test func compositionAndPickingAgreeOnStacking() throws {
        var manager = try ready()
        var output = try LayerOutput(width: 640, height: 480)
        let root = [UInt8](repeating: 0, count: 640 * 480 * 4)
        let upper = [UInt8](repeating: 45, count: 640 * 480 * 4)
        let lower = [UInt8](repeating: 82, count: 640 * 480 * 4)
        var pixels = root
        var span = pixels.mutableSpan
        manager.point(try press(430, 140), hit: .back, at: 0.1)
        manager.point(try press(330, 140), hit: nil, at: 0.2)
        manager.resetPointer()
        manager.point(try press(120, 180), hit: .front, at: 0.3)
        let sample = Point(280, 200)
        let i = (200 * 640 + 280) * 4
        try output.desktop(manager, wallpaper: root.span, back: lower.span, front: upper.span, font: [], into: &span)
        #expect(output.hit(sample) == .front)
        #expect(span[i] == 45)
        manager.point(try press(440, 174), hit: .back, at: 1)
        try output.desktop(manager, wallpaper: root.span, back: lower.span, front: upper.span, font: [], into: &span)
        #expect(output.hit(sample) == .back)
        #expect(span[i] == 82)
    }
}
