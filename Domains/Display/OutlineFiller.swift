/// Fills an ``Outline`` with a colour into a frame, smoothing its border.
///
/// Each curve is cut into straight edges. Each pixel is sampled on a grid of four by four points;
/// a point lies inside when a row through it crosses the border an odd number of times to its left
/// (the even-odd rule). The colour goes over the pixel in the share of its points that lie inside,
/// so a border pixel blends with what was there.
struct OutlineFiller {
    /// The samples of a pixel along each side.
    static let samplesPerSide = 4

    /// The samples of a pixel: four by four.
    static let samplesPerPixel = 16

    /// The straight edges each curve is cut into, enough that none strays visibly from its curve
    /// at the logo's size.
    static let edgesPerCurve = 16

    /// Where a sample lies within its share of a pixel: in the middle of it.
    private static let sampleMiddle: Float = 0.5

    /// The outline's border, cut into edges.
    private var edges: [Edge] = []

    /// Where one row of samples crosses the border, left to right once sorted.
    private var crossings: [Float] = []

    /// How many samples of each pixel of the current row lie inside.
    private var coverage: [Int]

    /// The screen's width in pixels.
    private let width: Int

    /// The screen's height in pixels.
    private let height: Int

    /// A filler of `outline` on a screen `width` by `height` pixels.
    init(_ outline: some Outline, width: Int, height: Int) {
        self.width = width
        self.height = height
        coverage = [Int](repeating: 0, count: width)

        for index in 0..<outline.curveCount {
            let curve = outline.curve(index)

            for step in 0..<Self.edgesPerCurve {
                let start = curve.point(at: Float(step) / Float(Self.edgesPerCurve))
                let end = curve.point(at: Float(step + 1) / Float(Self.edgesPerCurve))

                if let edge = Edge(start, end) {
                    edges.append(edge)
                }
            }
        }
    }

    /// Puts `colour` over the outline's pixels in `bytes`, a frame of the screen's size.
    mutating func fill(with colour: Colour, into bytes: inout MutableSpan<UInt8>) {
        for row in rows() {
            cover(row)
            blend(row, with: colour, into: &bytes)
        }
    }

    /// The rows of pixels the outline's edges reach, within the screen.
    private func rows() -> Range<Int> {
        var top = Float(height)
        var bottom: Float = 0

        for edge in edges {
            top = min(top, edge.top.y)
            bottom = max(bottom, edge.bottom.y)
        }

        let first = max(0, Int(top))
        let last = min(height, Int(bottom.rounded(.up)))
        return first..<max(first, last)
    }

    /// Counts in ``coverage`` how many samples of each pixel of `row` lie inside.
    private mutating func cover(_ row: Int) {
        for column in 0..<width {
            coverage[column] = 0
        }

        for sampleRow in 0..<Self.samplesPerSide {
            let y = Float(row) + (Float(sampleRow) + Self.sampleMiddle) / Float(Self.samplesPerSide)
            crossings.removeAll(keepingCapacity: true)

            for edge in edges {
                if let x = edge.crossing(at: y) {
                    crossings.append(x)
                }
            }

            crossings.sort()
            var pair = 0

            while pair + 1 < crossings.count {
                coverSamples(from: crossings[pair], to: crossings[pair + 1])
                pair += 2
            }
        }
    }

    /// Counts the samples of one row of samples from `left` up to `right` in their pixels.
    private mutating func coverSamples(from left: Float, to right: Float) {
        let sampleCount = width * Self.samplesPerSide
        let first = max(0, firstSample(rightOf: left))
        let end = min(sampleCount, firstSample(rightOf: right))
        var sample = first

        while sample < end {
            let pixel = sample / Self.samplesPerSide
            let pixelEnd = min(end, (pixel + 1) * Self.samplesPerSide)
            coverage[pixel] += pixelEnd - sample
            sample = pixelEnd
        }
    }

    /// The first sample of a row at or right of `x`: sample `n` lies at `(n + 0.5) / 4`.
    private func firstSample(rightOf x: Float) -> Int {
        Int((x * Float(Self.samplesPerSide) - Self.sampleMiddle).rounded(.up))
    }

    /// Puts `colour` over each pixel of `row` in the share of its samples inside.
    private func blend(_ row: Int, with colour: Colour, into bytes: inout MutableSpan<UInt8>) {
        for column in 0..<width where coverage[column] > 0 {
            let pixel = row * width + column
            let under = Pixels.colour(at: pixel, in: bytes)
            let over = under.covered(by: colour, share: coverage[column], of: Self.samplesPerPixel)
            Pixels.store(over, at: pixel, in: &bytes)
        }
    }
}
