import Screen

/// What the painter draws under the bird: a bar that fills from the left as the frames go by, white
/// over a dark gray track, as a computer shows while it starts.
///
/// The host's check draws the same at the last frame (`Tests/Boot/check-display.py`).
enum ProgressBar {
    /// The track's width in pixels: one and a half times the bird's.
    static let width = 144

    /// The track's height in pixels.
    static let height = 4

    /// Where the track's top row lies: 72 rows, three fifths of the bird's width, under the screen's
    /// middle.
    static let top = 312

    /// Each channel of the track's colour.
    private static let trackChannel: UInt8 = 0x40

    /// The track's colour: a dark gray.
    private static var trackColour: Colour {
        Colour(red: trackChannel, green: trackChannel, blue: trackChannel)
    }

    /// The columns the bar fills at frame `frame` of `frameCount`: a share of the track, rounded
    /// down, so the last frame fills it whole.
    static func filledWidth(atFrame frame: Int, of frameCount: Int) -> Int {
        width * frame / frameCount
    }

    /// Draws the bar at frame `frame` of `frameCount` into `bytes`, a frame of the screen: the
    /// track, then its filled part, so whatever an earlier frame left there is drawn over.
    static func draw(atFrame frame: Int, of frameCount: Int, into bytes: inout MutableSpan<UInt8>) {
        let left = (Screen.width - width) / 2
        let filled = filledWidth(atFrame: frame, of: frameCount)

        for row in top..<top + height {
            for column in 0..<width {
                let colour = column < filled ? Colour.white : trackColour
                Pixels.store(colour, at: row * Screen.width + left + column, in: &bytes)
            }
        }
    }
}
