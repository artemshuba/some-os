import AppKit
import QuartzCore
import SomeGraphics

/// The entire someOS scene is one BGRX image in one view. Request callbacks only while moving.
final class LayerView: NSView {
    private var canvas: Canvas?
    private var moved = false
    private var link: CADisplayLink?
    private var origin: NSPoint?
    private var pressedAt: Double = 0
    private var start = Point(0, 0)
    private var dragged = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }

        let source = displayLink(target: self, selector: #selector(frame(_:)))
        source.isPaused = true
        source.add(to: .main, forMode: .common)
        link = source
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        origin = event.locationInWindow
        pressedAt = CACurrentMediaTime()
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let canvas else { return }
        let dx = Float(event.locationInWindow.x - origin.x)
        let dy = Float(origin.y - event.locationInWindow.y)
        let time = CACurrentMediaTime()

        do {
            if !dragged {
                start = canvas.offset
                try canvas.drag(to: start, at: pressedAt)
                link?.isPaused = true
                dragged = true
            }

            try canvas.drag(to: Point(start.x + dx, start.y + dy), at: time)
            needsDisplay = true
        } catch {
            NSSound.beep()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let canvas, origin != nil else { return }
        origin = nil
        moved = dragged ? canvas.offset.x > 46 : !moved
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let time = CACurrentMediaTime()

        do {
            try canvas.move(to: moved, at: time, reduced: reduced)
            link?.isPaused = try !canvas.sample(at: time)
            needsDisplay = true
        } catch {
            NSSound.beep()
        }
    }

    @objc private func frame(_ sender: CADisplayLink) {
        guard let canvas else { return }
        let start = CACurrentMediaTime()

        do {
            sender.isPaused = try !canvas.sample(at: start)
            needsDisplay = true
        } catch {
            sender.isPaused = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let backing = convertToBacking(bounds)
        let width = Int(backing.width.rounded())
        let height = Int(backing.height.rounded())
        let scale = Float(window?.backingScaleFactor ?? 1)
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        do {
            if canvas == nil {
                canvas = try Canvas(width: width, height: height, scale: scale)
                try canvas?.open()
            }

            try canvas?.resize(width: width, height: height, scale: scale)
        } catch {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            return
        }

        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let canvas, let source = CGDataProvider(data: Data(canvas.pixels) as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: source, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)
        else { return }

        context.draw(image, in: bounds)
    }
}
