import SomeGraphics
import Testing

extension WindowTests {
    @Test func resizeWhileRestoringStaysInsideTheDesktop() throws {
        var manager = WindowManager()
        var decoder = PointerDecoder(.absolute(0, 639, 0, 479))

        func click(_ x: Int32, _ y: Int32, at time: Double) {
            var samples: [PointerSample] = []
            _ = decoder.receive(InputCode.absolute, InputCode.x, x, into: &samples)
            _ = decoder.receive(InputCode.absolute, InputCode.y, y, into: &samples)
            _ = decoder.receive(InputCode.key, InputCode.left, 1, into: &samples)
            _ = decoder.receive(InputCode.key, InputCode.left, 0, into: &samples)
            _ = decoder.receive(InputCode.sync, InputCode.report, 0, into: &samples)
            for sample in samples { manager.point(sample, hit: .back, at: time) }
        }

        func paint() throws {
            let frame = manager[.back].desired
            let ticket = manager[.back].begin()
            let serial = try #require(ticket)
            let count = try #require(frame.contentBytes)
            let accepted = manager[.back].commit(
                serial, frame.contentWidth, frame.contentHeight, bytes: (count + 4095) / 4096 * 4096, pageSize: 4096)
            try #require(accepted)
        }

        try paint()
        click(575, 139, at: 1)
        try paint()
        #expect(manager[.back].frame == WindowFrame(10, 38, 620, 390))

        // Restore is still in flight when the pointer touches the old maximized corner.
        click(589, 53, at: 2)
        let restoring = manager[.back].begin()
        try #require(restoring != nil)
        click(625, 423, at: 3)

        let next = manager[.back].desired
        #expect(next.x + next.width <= 630)
        #expect(next.y + next.height <= 428)
    }
}
