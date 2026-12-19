/// Linux evdev coordinates from one calibrated virtio-input port.
public enum PointerMode: BitwiseCopyable, Sendable {
    case relative
    case absolute(Int32, Int32, Int32, Int32)
}

/// An edge carries the complete new button mask. A wheel step is delivered once per report.
public struct PointerSample: BitwiseCopyable, Sendable {
    public let pixel: Point
    public let buttons: UInt8
    public let changed: UInt8
    public let wheel: Int
    public var motionOnly: Bool { changed == 0 && wheel == 0 }
}

/// One bounded report at a time. Never publish either half of a dropped report.
public struct PointerDecoder {
    private let mode: PointerMode
    private let size: DesktopSize
    private var x: Int
    private var y: Int
    private var dx = 0
    private var dy = 0
    private var wheel = 0
    private var buttons: UInt8 = 0
    private var edges: [UInt8] = []
    private var dropped = false

    public init(_ mode: PointerMode, size: DesktopSize = .demo) {
        self.mode = mode
        self.size = size
        x = size.width / 2
        y = size.height / 2
    }

    /// Return false at the synchronization boundary to cancel the previous stream.
    public mutating func receive(_ type: UInt16, _ code: UInt16, _ value: Int32, into samples: inout [PointerSample])
        -> Bool
    {
        if type == InputCode.sync && code == InputCode.report {
            if dropped {
                self = PointerDecoder(mode, size: size)
                return false
            }
            finish(&samples)
        } else if type == InputCode.sync && code == InputCode.dropped {
            dropped = true
        } else if type == InputCode.key && (InputCode.left...InputCode.middle).contains(code)
            && (value == 0 || value == 1)
        {
            let bit: UInt8 = 1 << (code - InputCode.left)
            let next = value == 1 ? buttons | bit : buttons & ~bit
            if buttons != next {
                guard edges.count < 32 else {
                    dropped = true
                    return true
                }
                edges.append(next)
                buttons = next
            }
        } else if type == InputCode.relative && code == InputCode.wheel {
            wheel = Self.add(wheel, value)
        } else if type == InputCode.relative, case .relative = mode {
            if code == InputCode.x { dx = Self.add(dx, value) }
            if code == InputCode.y { dy = Self.add(dy, value) }
        } else if type == InputCode.absolute, case .absolute(let left, let right, let top, let bottom) = mode {
            if code == InputCode.x { dx = Self.map(value, left, right, size.width - 1) - x }
            if code == InputCode.y { dy = Self.map(value, top, bottom, size.height - 1) - y }
        }
        return true
    }

    private static func add(_ sum: Int, _ value: Int32) -> Int {
        Int(Int32(clamping: sum + Int(value)))
    }

    private static func map(_ value: Int32, _ low: Int32, _ high: Int32, _ last: Int) -> Int {
        guard low < high else { return 0 }
        let range = Int(high) - Int(low)
        let offset = Int(min(high, max(low, value))) - Int(low)
        return (offset * last + range / 2) / range
    }

    private var previous: UInt8 = 0

    private mutating func finish(_ samples: inout [PointerSample]) {
        let oldX = x
        let oldY = y
        x = min(size.width - 1, max(0, x + dx))
        y = min(size.height - 1, max(0, y + dy))
        dx = 0
        dy = 0
        let pixel = Point(Float(x), Float(y))
        if edges.isEmpty && (x != oldX || y != oldY || wheel != 0) {
            samples.append(PointerSample(pixel: pixel, buttons: buttons, changed: 0, wheel: wheel))
        }
        for mask in edges {
            samples.append(PointerSample(pixel: pixel, buttons: mask, changed: previous ^ mask, wheel: wheel))
            previous = mask
            wheel = 0
        }
        edges.removeAll(keepingCapacity: true)
        wheel = 0
    }
}
