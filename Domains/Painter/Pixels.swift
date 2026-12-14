import Screen

/// The layout of a frame's pixels, ``Screen``'s: rows of pixels left to right, top to bottom, each
/// four bytes, blue, green, red, then one the device ignores.
enum Pixels {
    /// Where blue lies in a pixel.
    private static let blueOffset = 0

    /// Where green lies in a pixel.
    private static let greenOffset = 1

    /// Where red lies in a pixel.
    private static let redOffset = 2

    /// Where the unused byte lies in a pixel.
    private static let unusedOffset = 3

    /// The value the unused byte is given.
    private static let unused: UInt8 = 0

    /// Paints every pixel of `bytes` `colour`.
    static func fill(_ bytes: inout MutableSpan<UInt8>, with colour: Colour) {
        for pixel in 0..<bytes.count / Screen.pixelByteCount {
            store(colour, at: pixel, in: &bytes)
        }
    }

    /// The colour of pixel `index`, counted along the rows.
    static func colour(at index: Int, in bytes: borrowing MutableSpan<UInt8>) -> Colour {
        let start = index * Screen.pixelByteCount
        return Colour(red: bytes[start + redOffset], green: bytes[start + greenOffset], blue: bytes[start + blueOffset])
    }

    /// Paints pixel `index`, counted along the rows, `colour`.
    static func store(_ colour: Colour, at index: Int, in bytes: inout MutableSpan<UInt8>) {
        let start = index * Screen.pixelByteCount
        bytes[start + blueOffset] = colour.blue
        bytes[start + greenOffset] = colour.green
        bytes[start + redOffset] = colour.red
        bytes[start + unusedOffset] = unused
    }
}
