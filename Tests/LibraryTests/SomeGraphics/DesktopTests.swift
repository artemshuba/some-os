import SomeGraphics
import Testing

struct DesktopTests {
    @Test func desktopLimitsAndWorkArea() throws {
        #expect(DesktopSize(width: 639, height: 480) == nil)
        #expect(DesktopSize(width: 640, height: 479) == nil)
        #expect(DesktopSize(width: 3841, height: 720) == nil)
        #expect(DesktopSize(width: 1920, height: 2161) == nil)
        #expect(DesktopSize(width: 1920, height: Int.max) == nil)
        for (width, height) in [(640, 480), (641, 481), (1280, 720), (640, 2160), (3840, 480), (3840, 2160)] {
            let size = try #require(DesktopSize(width: width, height: height))
            #expect(size.workArea == WindowFrame(10, 38, width - 20, height - 90))
            let manager = WindowManager(size: size)
            let terminal = manager[.front].frame
            let system = manager[.back].frame
            #expect(terminal.x + terminal.width < system.x)
            for box in [terminal, system] {
                #expect(box.x >= 10 && box.y >= 38)
                #expect(box.x + box.width <= width - 10 && box.y + box.height <= height - 52)
            }
        }
    }

    @Test func pointerUsesDetectedSizeAfterReset() throws {
        let size = try #require(DesktopSize(width: 1001, height: 701))
        var tablet = PointerDecoder(.absolute(0, 32767, 0, 32767), size: size)
        var samples: [PointerSample] = []
        _ = tablet.receive(0, 3, 0, into: &samples)
        let accepted = tablet.receive(0, 0, 0, into: &samples)
        #expect(!accepted)
        _ = tablet.receive(3, 0, 32767, into: &samples)
        _ = tablet.receive(3, 1, 32767, into: &samples)
        _ = tablet.receive(0, 0, 0, into: &samples)
        #expect(samples.last?.pixel == Point(1000, 700))
        var mouse = PointerDecoder(.relative, size: size)
        _ = mouse.receive(2, 0, 1, into: &samples)
        _ = mouse.receive(0, 0, 0, into: &samples)
        #expect(samples.last?.pixel == Point(501, 350))
        _ = mouse.receive(2, 0, .max, into: &samples)
        _ = mouse.receive(2, 1, .max, into: &samples)
        _ = mouse.receive(0, 0, 0, into: &samples)
        #expect(samples.last?.pixel == Point(1000, 700))
    }

    @Test func paddedPageDoesNotChangeTheVisibleExtent() throws {
        let size = try #require(DesktopSize(width: 1001, height: 701))
        let manager = WindowManager(size: size)
        let count = size.byteCount
        let paper = [UInt8](repeating: 72, count: (count + 4095) / 4096 * 4096)
        var pixels = [UInt8](repeating: 99, count: paper.count)
        var output = try LayerOutput(width: size.width, height: size.height, logicalSize: size)
        let empty: [UInt8] = []
        var span = pixels.mutableSpan
        try output.desktop(manager, wallpaper: paper.span, back: empty.span, front: empty.span, font: [], into: &span)
        #expect(span[0] == 72 && span[count] == 99)
        #expect(span[count - 1] == 0)
        let short = paper.span.extracting(0..<(count - 1))
        do {
            try output.desktop(manager, wallpaper: short, back: empty.span, front: empty.span, font: [], into: &span)
            Issue.record("Accepted a short wallpaper")
        } catch {
            #expect(error == .invalidLayout)
        }
    }
}
