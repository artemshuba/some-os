/// What the display draws: eight vertical bars of equal width, in the order of a television's
/// colour bars, so that a screenshot can be checked pixel by pixel. The host's check knows the same
/// colours (`Tests/Boot/check-display.py`).
enum TestPattern {
    /// How many bars there are.
    static let barCount = 8

    /// The bytes of a pixel in `B8G8R8X8_UNORM`: blue, green, red, then one the device ignores.
    static let pixelByteCount = 4

    /// A colour channel at its full value.
    static let full: UInt8 = 0xff

    /// A colour channel off.
    static let none: UInt8 = 0

    /// Where blue lies in a pixel.
    private static let blueOffset = 0

    /// Where green lies in a pixel.
    private static let greenOffset = 1

    /// Where red lies in a pixel.
    private static let redOffset = 2

    /// Where the unused byte lies in a pixel.
    private static let unusedOffset = 3

    /// Draws the bars into `bytes`, rows of `width` pixels, `height` of them, left to right. A last
    /// bar takes the columns a width not a multiple of eight leaves.
    static func draw(into bytes: inout MutableSpan<UInt8>, width: Int, height: Int) {
        for row in 0..<height {
            for column in 0..<width {
                let bar = column * barCount / width
                let colour = colour(ofBar: bar)
                let pixel = (row * width + column) * pixelByteCount
                bytes[pixel + blueOffset] = colour.blue
                bytes[pixel + greenOffset] = colour.green
                bytes[pixel + redOffset] = colour.red
                bytes[pixel + unusedOffset] = none
            }
        }
    }

    /// Fills `bytes` with `value`.
    static func fill(_ bytes: inout MutableSpan<UInt8>, with value: UInt8) {
        for index in bytes.indices {
            bytes[index] = value
        }
    }

    /// The colour of bar `index`, from the left: white, yellow, cyan, green, magenta, red, blue and
    /// black.
    static func colour(ofBar index: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
        switch index {
        case 0: (full, full, full)
        case 1: (full, full, none)
        case 2: (none, full, full)
        case 3: (none, full, none)
        case 4: (full, none, full)
        case 5: (full, none, none)
        case 6: (none, none, full)
        default: (none, none, none)
        }
    }
}
