/// Straight RGBA in encoded sRGB, with eight bits per channel.
public struct Color {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: UInt8

    /// An opaque color unless an explicit alpha is supplied.
    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}
