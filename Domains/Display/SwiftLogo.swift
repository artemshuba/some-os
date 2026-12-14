/// What the display draws: the Swift logo, a white bird on an orange square with rounded corners,
/// in the middle of a black screen. Its sizes are shares of the screen's height, so it fits any
/// screen wider than tall. The host's check draws the same (`Tests/Boot/check-display.py`).
enum SwiftLogo {
    /// The square's side, as a share of the screen's height.
    private static let sideShare: Float = 0.8

    /// The radius of the square's corners, as a share of its side.
    private static let radiusShare: Float = 0.225

    /// The bird's width, as a share of the square's side.
    private static let birdShare: Float = 0.7

    /// Half of a length: the square's half side, and the screen's middle.
    private static let half: Float = 0.5

    /// Draws the logo into `bytes`, a frame `width` by `height` pixels.
    static func draw(into bytes: inout MutableSpan<UInt8>, width: Int, height: Int) {
        let centre = Point(Float(width) * half, Float(height) * half)
        let side = Float(height) * sideShare
        let square = RoundedSquare(centre: centre, halfSide: side * half, radius: side * radiusShare)
        let bird = SwiftBird(scale: side * birdShare / SwiftBird.width, centre: centre)

        Pixels.fill(&bytes, with: .black)
        var filler = OutlineFiller(square, width: width, height: height)
        filler.fill(with: .swiftOrange, into: &bytes)
        filler = OutlineFiller(bird, width: width, height: height)
        filler.fill(with: .white, into: &bytes)
    }
}
