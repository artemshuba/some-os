import AppKit

/// The entire someOS scene is one BGRX image in one view. No display timer.
final class LayerView: NSView {
    private var canvas: Canvas?
    private var moved = false

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        moved.toggle()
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
            try canvas?.moveFront(moved)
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
