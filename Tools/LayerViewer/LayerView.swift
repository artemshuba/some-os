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
    private var firstDraw: Double?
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
        guard let canvas else { return }
        link?.isPaused = true
        origin = event.locationInWindow
        start = canvas.offset
        pressedAt = event.timestamp
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let canvas else { return }
        let dx = Float(event.locationInWindow.x - origin.x)
        let dy = Float(origin.y - event.locationInWindow.y)
        guard dragged || dx * dx + dy * dy >= 4 else { return }

        do {
            if !dragged {
                try canvas.drag(to: start, at: pressedAt)
                dragged = true
            }

            try canvas.drag(to: Point(start.x + dx, start.y + dy), at: event.timestamp)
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

        do {
            try canvas.move(to: moved, at: event.timestamp, reduced: reduced)
            firstDraw = nil
            link?.isPaused = false
            needsDisplay = true
        } catch {
            NSSound.beep()
        }
    }

    /// Display-link callbacks may be coalesced. Only drawing advances the visible state.
    @objc private func frame(_ sender: CADisplayLink) {
        needsDisplay = true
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

            if let canvas, let link, !link.isPaused {
                let now = CACurrentMediaTime()
                let start = firstDraw ?? now
                firstDraw = start
                link.isPaused = try !canvas.sample(elapsed: now - start)
            }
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
