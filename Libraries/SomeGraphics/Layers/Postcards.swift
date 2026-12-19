/// Two original landscapes. Only the image producers call drawing(), once per grant.
public enum Postcards {
    /// Position and pivot are separate from the retained image. Movement only changes the matrix.
    public static func placement(_ owner: LayerID.Owner, moved: Bool = false, offset: Point? = nil)
        -> LayerTransaction
    {
        let back = owner == .back
        var root = Layer(at: back ? Point(54, 60) : Point(164, 146), size: Size(320, 240), order: owner.rawValue)
        root.pivot = Point(160, 120)
        root.transform =
            back
            ? AffineTransform(b: -0.07, c: 0.07, tx: moved ? 106 : 0, ty: moved ? 60 : 0)
            : AffineTransform(b: 0.085, c: -0.085, tx: moved ? 92 : 0, ty: moved ? 38 : 0)
        if let offset {
            root.transform = AffineTransform(b: root.transform.b, c: root.transform.c, tx: offset.x, ty: offset.y)
        }
        root.clip = Rect(0, 0, 320, 240)
        root.opacity = back ? 255 : 241

        let id = LayerID(owner, 0)
        let change = LayerTransaction.Change(id, root)
        if moved || offset != nil { return LayerTransaction(change) }

        var image = Layer(at: Point(0, 0), size: root.size, content: owner)
        image.parent = id

        return LayerTransaction(change, .init(LayerID(owner, 1), image))
    }

    /// The two producers use the same transparent image layout and an opaque paper border.
    public static func drawing(_ owner: LayerID.Owner) throws(GraphicsError) -> DrawList {
        var g = GraphicsContext()
        let paper = Color(255, 246, 222)
        let ink = Color(28, 54, 76)
        g.fill(Rect(0, 0, 320, 240), radius: 16, with: .solid(paper))
        g.save()
        g.clip(to: Rect(12, 12, 296, 190))

        if owner == .back {
            day(&g)
        } else {
            night(&g)
        }

        g.restore()
        let warm = [Color(240, 98, 57), Color(255, 178, 80), ink]
        let cool = [Color(17, 148, 146), Color(65, 203, 176), ink]
        let swatches = owner == .back ? warm : cool

        for i in 0..<3 {
            g.circle(at: Point(Float(23 + 15 * i), 220), radius: 5, with: .solid(swatches[i]))
        }

        for i in 0..<(owner == .back ? 1 : 2) {
            let x = Float(299 - i * 8)
            g.line(from: Point(x - 4, 226), to: Point(x + 2, 214), width: 3, with: .solid(ink))
        }

        return try g.finish()
    }

    /// Stable checksum of all four channels before the platform interprets the colors.
    public static func checksum(_ bytes: Span<UInt8>) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037

        for index in 0..<bytes.count {
            hash = (hash ^ UInt64(bytes[index])) &* 1_099_511_628_211
        }

        return hash
    }

    private static func day(_ g: inout GraphicsContext) {
        g.fill(
            Rect(0, 0, 320, 210), with: .linear(Point(0, 12), Point(0, 170), Color(246, 98, 61), Color(255, 208, 112)))
        g.circle(at: Point(112, 90), radius: 49, with: .solid(Color(255, 239, 167)))

        for i in 0..<4 {
            g.fill(Rect(52, Float(94 + i * 9), 120, Float(i + 1)), with: .solid(Color(255, 161, 85)))
        }

        ridge(
            [Point(0, 150), Point(70, 112), Point(122, 147), Point(223, 70), Point(320, 122)],
            Color(208, 73, 56), &g)
        ridge(
            [Point(0, 94), Point(83, 151), Point(130, 126), Point(210, 178), Point(320, 111)],
            Color(123, 56, 71), &g)
        ridge(
            [Point(0, 156), Point(73, 173), Point(170, 143), Point(248, 172), Point(320, 142)],
            Color(43, 49, 75), &g)
    }

    private static func ridge(_ peaks: [Point], _ color: Color, _ g: inout GraphicsContext) {
        var path = Path()
        path.move(to: Point(0, 210))

        for p in peaks {
            path.line(to: p)
        }

        path.line(to: Point(320, 210))
        path.close()
        g.fill(path, with: .solid(color))
    }

    private static func night(_ g: inout GraphicsContext) {
        let sky = Color(24, 44, 87)
        let light = Color(212, 252, 206)
        g.fill(Rect(0, 0, 320, 210), with: .linear(Point(0, 60), Point(0, 146), sky, Color(27, 145, 153)))
        g.circle(at: Point(217, 64), radius: 32, with: .solid(light))
        g.circle(at: Point(205, 51), radius: 29, with: .solid(sky))

        for i in 0..<21 {
            let x = Float(26 + (i * 73) % 264)
            if x > 176 && x < 254 { continue }
            g.circle(at: Point(x, Float(23 + i * 37 % 74)), radius: i % 4 == 0 ? 2 : 1, with: .solid(light))
        }

        g.fill(Rect(0, 138, 320, 70), with: .linear(Point(0, 138), Point(0, 202), Color(53, 201, 168), sky))
        ridge(
            [Point(0, 84), Point(55, 119), Point(79, 104), Point(159, 146), Point(320, 146)],
            Color(23, 86, 107), &g)
        g.fill(Rect(0, 146, 320, 64), with: .linear(Point(0, 146), Point(0, 202), Color(29, 165, 153), sky))

        for i in 0..<9 {
            let x = Float(207 + (i * 13) % 24)
            let w = Float(32 - 3 * i)
            g.fill(Rect(x - w, Float(142 + i * 6), 2 * w, 2), with: .solid(light))
        }

        ridge(
            [Point(0, 125), Point(38, 129), Point(138, 184), Point(320, 207)], Color(14, 43, 68), &g)
    }
}
