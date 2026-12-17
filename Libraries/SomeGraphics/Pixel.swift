/// Premultiplied source channels widened for integer products.
struct Pixel {
    let red: Int
    let green: Int
    let blue: Int
    let alpha: Int

    /// Solid colors fold coverage into alpha before premultiplication.
    init(_ color: Color, coverage: Int = 255) {
        alpha = Self.multiply(Int(color.alpha), coverage)
        red = Self.multiply(Int(color.red), alpha)
        green = Self.multiply(Int(color.green), alpha)
        blue = Self.multiply(Int(color.blue), alpha)
    }

    /// Round each premultiplied channel to the nearest byte, then scale it by coverage.
    init(_ first: Color, _ last: Color, fraction: Float, coverage: Int) {
        let start = Pixel(first)
        let end = Pixel(last)
        let t = min(1, max(0, fraction))

        func channel(_ a: Int, _ b: Int) -> Int {
            Self.multiply(Int(Float(a) + Float(b - a) * t + 0.5), coverage)
        }

        red = channel(start.red, end.red)
        green = channel(start.green, end.green)
        blue = channel(start.blue, end.blue)
        alpha = channel(start.alpha, end.alpha)
    }

    /// Untrusted image channels cannot exceed alpha, even if a client supplies malformed pixels.
    init(image: Span<UInt8>, at offset: Int, opacity: Int) {
        let a = Int(image[offset + 3])
        alpha = Self.multiply(a, opacity)
        red = Self.multiply(min(a, Int(image[offset + 2])), opacity)
        green = Self.multiply(min(a, Int(image[offset + 1])), opacity)
        blue = Self.multiply(min(a, Int(image[offset])), opacity)
    }

    /// Source over an opaque display or a translucent layer.
    func blend(at offset: Int, in bytes: inout MutableSpan<UInt8>, format: RasterTarget.Format) {
        let remaining = 255 - alpha
        bytes[offset] = UInt8(blue + Self.multiply(Int(bytes[offset]), remaining))
        bytes[offset + 1] = UInt8(green + Self.multiply(Int(bytes[offset + 1]), remaining))
        bytes[offset + 2] = UInt8(red + Self.multiply(Int(bytes[offset + 2]), remaining))
        bytes[offset + 3] =
            format == .bgrx8 ? 0 : UInt8(alpha + Self.multiply(Int(bytes[offset + 3]), remaining))
    }

    private static func multiply(_ lhs: Int, _ rhs: Int) -> Int {
        (lhs * rhs + 127) / 255
    }
}
