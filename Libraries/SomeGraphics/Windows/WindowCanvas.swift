/// Integer BGRX primitives for the desktop's opaque, tightly packed client images.
public struct WindowCanvas {
    public let width: Int
    public let height: Int
    private let font: [UInt16]

    public init(width: Int, height: Int, font: [UInt16]) {
        self.width = width
        self.height = height
        self.font = font
    }

    public func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt32, _ bytes: inout MutableSpan<UInt8>) {
        let start = max(0, x)
        let end = min(width, x + w)
        let first = max(0, y)
        let last = min(height, y + h)
        guard start < end, first < last else { return }
        for row in first..<last {
            var index = (row * width + start) * 4
            for _ in start..<end {
                put(color, at: index, &bytes)
                index += 4
            }
        }
    }

    public func text(_ string: String, _ x: Int, _ y: Int, _ color: UInt32, _ bytes: inout MutableSpan<UInt8>) {
        var column = x
        for byte in string.utf8 {
            glyph(byte, column, y, color, &bytes)
            column += 8
        }
    }

    public func glyph(_ byte: UInt8, _ x: Int, _ y: Int, _ color: UInt32, _ bytes: inout MutableSpan<UInt8>) {
        guard x >= 0, y >= 0, x + 8 <= width, y + 16 <= height, font.count >= 95 * 16 else { return }
        let code = (32...126).contains(byte) ? Int(byte) : 63
        for row in 0..<16 {
            let bits = font[(code - 32) * 16 + row]
            for column in 0..<8 where bits & (0x8000 >> column) != 0 {
                put(color, at: ((y + row) * width + x + column) * 4, &bytes)
            }
        }
    }

    private func put(_ color: UInt32, at index: Int, _ bytes: inout MutableSpan<UInt8>) {
        bytes[index] = UInt8(truncatingIfNeeded: color)
        bytes[index + 1] = UInt8(truncatingIfNeeded: color >> 8)
        bytes[index + 2] = UInt8(truncatingIfNeeded: color >> 16)
        bytes[index + 3] = 0
    }

    func window(
        _ owner: LayerID.Owner, _ manager: WindowManager, _ image: Span<UInt8>, _ bytes: inout MutableSpan<UInt8>
    ) throws(GraphicsError) {
        let record = manager[owner]
        let box = record.placement(owner)
        let source = record.frame
        guard let count = source.contentBytes, count <= image.count,
            box.x >= 0, box.y >= 0, box.x <= width - box.width, box.y <= height - box.height
        else { throw .invalidLayout }
        let active = manager.focus == owner
        let face = active ? DesktopPalette.ink : DesktopPalette.secondary
        let x = box.x
        let y = box.y
        let w = box.width
        let h = box.height
        fill(x + 5, y + 6, w, h, 0xB8AEA5, &bytes)
        fill(x, y, w, h, DesktopPalette.ink, &bytes)
        fill(x + 2, y + 2, w - 4, 26, active ? DesktopPalette.accent : DesktopPalette.inactive, &bytes)
        if w > 210 {
            text(owner == .front ? ">_  Terminal" : "i   System", x + 12, y + 6, face, &bytes)
            fill(x + w - 72, y + 18, 11, 2, face, &bytes)
            let slot = x + w - 47
            fill(slot, y + 9, 11, 2, face, &bytes)
            fill(slot, y + 18, 11, 1, face, &bytes)
            fill(slot, y + 10, 1, 8, face, &bytes)
            fill(slot + 10, y + 10, 1, 8, face, &bytes)
            for i in 0..<10 {
                fill(x + w - 21 + i, y + 9 + i, 2, 1, face, &bytes)
                fill(x + w - 12 - i, y + 9 + i, 2, 1, face, &bytes)
            }
        }

        for row in 0..<box.contentHeight {
            let v = row * source.contentHeight / box.contentHeight
            var dst = ((y + 28 + row) * width + x + 2) * 4
            for col in 0..<box.contentWidth {
                let u = col * source.contentWidth / box.contentWidth
                let src = (v * source.contentWidth + u) * 4
                bytes[dst] = image[src]
                bytes[dst + 1] = image[src + 1]
                bytes[dst + 2] = image[src + 2]
                bytes[dst + 3] = 0
                dst += 4
            }
        }
        if !record.maximized && h >= 50 {
            for i in 0..<3 {
                fill(x + w - 6 - i * 4, y + h - 6, 2, 2, DesktopPalette.rule, &bytes)
                fill(x + w - 6, y + h - 6 - i * 4, 2, 2, DesktopPalette.rule, &bytes)
            }
        }
    }

    func strip(_ manager: WindowManager, _ bytes: inout MutableSpan<UInt8>) {
        fill(0, manager.size.stripTop, width, 44, DesktopPalette.panel, &bytes)
        fill(0, manager.size.stripTop, width, 1, DesktopPalette.rule, &bytes)
        for owner in [LayerID.Owner.front, .back] where !manager[owner].closed {
            let tab = manager.size.tab(owner)
            let active = manager.focus == owner
            let background = active ? DesktopPalette.accent : DesktopPalette.inactive
            fill(tab.x, tab.y, tab.width, tab.height, background, &bytes)
            text(
                owner == .front ? ">_  Terminal" : "i   System", tab.x + 14, tab.y + 7,
                active ? DesktopPalette.ink : DesktopPalette.secondary, &bytes)
            if manager[owner].minimized { fill(tab.x + 120, tab.y + 18, 8, 2, DesktopPalette.detail, &bytes) }
        }
        let label = "\(width) x \(height)"
        text(label, width - 20 - 8 * label.utf8.count, height - 30, DesktopPalette.secondary, &bytes)
    }
}
