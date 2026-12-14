/// What the painter draws first into every surface: the bird of the Swift logo, small and white in
/// the middle of a black screen, as a computer shows its maker's mark while it starts. Its size is
/// a share of the screen's height, so it fits any screen wider than tall. The host's check draws
/// the same (`Tests/Boot/check-display.py`).
enum SwiftLogo {
    /// The bird's width, as a share of the screen's height: a fifth.
    private static let birdShare: Float = 0.2

    /// Half of a length: where the screen's middle lies.
    private static let half: Float = 0.5

    /// Draws the bird into `bytes`, a frame `width` by `height` pixels.
    static func draw(into bytes: inout MutableSpan<UInt8>, width: Int, height: Int) {
        let centre = Point(Float(width) * half, Float(height) * half)
        let bird = SwiftBird(scale: Float(height) * birdShare / SwiftBird.width, centre: centre)

        Pixels.fill(&bytes, with: .black)
        var filler = OutlineFiller(bird, width: width, height: height)
        filler.fill(with: .white, into: &bytes)
    }
}
