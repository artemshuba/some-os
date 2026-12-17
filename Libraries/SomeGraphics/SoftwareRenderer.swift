/// Replays validated commands into a single mutable loan. All refusals precede the first write.
public struct SoftwareRenderer {
    /// Four sample centers per axis, spaced one quarter pixel apart.
    private static let side = 4

    /// A scanline is processed in fixed blocks, independent of target dimensions.
    private static let block = 256

    private var coverage = [UInt8](repeating: 0, count: Self.block)
    private var crossings: [Float] = []

    /// Retained workspace payload, excluding array headers and the destination.
    public var workspaceBytes: Int {
        coverage.capacity + crossings.capacity * MemoryLayout<Float>.stride
    }

    /// The largest valid path needs at most one intersection per edge.
    public init() {
        crossings.reserveCapacity(GraphicsContext.maximumEdges)
    }

    /// The list owns no references into the destination, even after a successful draw.
    public mutating func draw(_ list: DrawList, target: RasterTarget, into bytes: inout MutableSpan<UInt8>)
        throws(GraphicsError)
    {
        guard target.fits(bytes.count) else { throw .invalidLayout }

        for command in list.commands where !command.bounds.isEmpty {
            let region = PixelRegion(command.bounds, target)
            guard !region.columns.isEmpty else { continue }

            for y in region.rows {
                var left = region.columns.lowerBound

                while left < region.columns.upperBound {
                    let right = min(left + Self.block, region.columns.upperBound)
                    render(command, left..<right, y, target, &bytes)
                    left = right
                }
            }
        }
    }

    private mutating func render(
        _ command: DrawList.Command, _ columns: Range<Int>, _ y: Int, _ target: RasterTarget,
        _ bytes: inout MutableSpan<UInt8>
    ) {
        if case .path(let outline) = command.shape {
            scan(outline, command.bounds, columns, y)
        }

        for x in columns {
            let center = Point(Float(x) + 0.5, Float(y) + 0.5)
            let local = command.inverse.apply(center)
            let amount: Int

            switch command.shape {
            case .aligned:
                amount = Self.alignedCoverage(command.bounds, x, y)
            case .rounded(let rect, let radius):
                amount = Self.roundedCoverage(rect, radius, command, x, y)
            case .path:
                amount = Self.weight(Int(coverage[x - columns.lowerBound]))
            case .mask(let origin, let width, let height, let samples):
                let u = local.x - origin.x
                let v = local.y - origin.y
                guard command.clip.contains(center), u >= 0, v >= 0, u < Float(width), v < Float(height) else {
                    continue
                }

                amount = Int(samples[Int(v) * width + Int(u)])
            }

            guard amount > 0 else { continue }

            let pixel = command.paint.sample(local, coverage: amount)
            pixel.blend(at: y * target.rowBytes + x * 4, in: &bytes, format: target.format)
        }
    }

    private static func weight(_ count: Int) -> Int {
        let total = side * side
        return (count * 255 + total / 2) / total
    }

    private static func sample(_ pixel: Int, _ index: Int) -> Float {
        Float(pixel) + (Float(index) + 0.5) / Float(side)
    }

    private static func alignedCoverage(_ bounds: Rect, _ x: Int, _ y: Int) -> Int {
        if bounds.origin.x <= Float(x), bounds.right >= Float(x + 1),
            bounds.origin.y <= Float(y), bounds.bottom >= Float(y + 1)
        {
            return 255
        }

        var horizontal = 0
        var vertical = 0

        for i in 0..<side {
            let u = sample(x, i)
            let v = sample(y, i)
            if u >= bounds.origin.x && u < bounds.right { horizontal += 1 }
            if v >= bounds.origin.y && v < bounds.bottom { vertical += 1 }
        }

        return weight(horizontal * vertical)
    }

    private static func roundedCoverage(
        _ rect: Rect, _ radius: Float, _ command: DrawList.Command, _ x: Int, _ y: Int
    ) -> Int {
        var count = 0

        for j in 0..<side {
            for i in 0..<side {
                let device = Point(sample(x, i), sample(y, j))
                guard command.clip.contains(device) else { continue }

                let p = command.inverse.apply(device)
                guard rect.contains(p) else { continue }

                let dx = max(0, max(rect.origin.x + radius - p.x, p.x - (rect.right - radius)))
                let dy = max(0, max(rect.origin.y + radius - p.y, p.y - (rect.bottom - radius)))

                if dx * dx + dy * dy <= radius * radius {
                    count += 1
                }
            }
        }

        return weight(count)
    }

    /// Intersect each subrow with the outline, then cover alternating intervals.
    private mutating func scan(_ outline: Outline, _ clip: Rect, _ columns: Range<Int>, _ row: Int) {
        for i in 0..<columns.count {
            coverage[i] = 0
        }

        for j in 0..<Self.side {
            let y = Self.sample(row, j)
            guard y >= clip.origin.y, y < clip.bottom else { continue }

            crossings.removeAll(keepingCapacity: true)

            for edge in outline.edges {
                guard let x = edge.crossing(y) else { continue }

                // Insertion sort needs no temporary allocation, even for a complex contour.
                var index = crossings.count
                crossings.append(x)

                while index > 0 && crossings[index - 1] > x {
                    crossings[index] = crossings[index - 1]
                    index -= 1
                }

                crossings[index] = x
            }

            var index = 0

            while index + 1 < crossings.count {
                let left = max(clip.origin.x, crossings[index])
                let right = min(clip.right, crossings[index + 1])
                let first = max(columns.lowerBound * Self.side, Self.firstSample(left))
                let end = min(columns.upperBound * Self.side, Self.firstSample(right))

                if first < end {
                    for sample in first..<end {
                        coverage[sample / Self.side - columns.lowerBound] += 1
                    }
                }

                index += 2
            }
        }
    }

    private static func firstSample(_ x: Float) -> Int {
        Int((x * Float(side) - 0.5).rounded(.up))
    }
}
