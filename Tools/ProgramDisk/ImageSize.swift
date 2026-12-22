import StoreFormat

/// The size of an image as it is written on a command line: `4194304`, `4M`, `1G` or `1T`.
enum ImageSize {
    /// How many bits each suffix shifts the number by.
    private static let shifts: [Character: Int] = ["K": 10, "M": 20, "G": 30, "T": 40]

    /// The bytes `text` says.
    ///
    /// - Throws: ``ProgramDiskError/badSize(_:)`` when it says none, no whole number of blocks, or more than a
    ///   file has.
    static func byteCount(in text: String) throws(ProgramDiskError) -> Int {
        var digits = text
        var shift = 0

        if let last = text.last, let suffix = shifts[last] {
            digits.removeLast()
            shift = suffix
        }

        // `Int` would take a sign.
        guard let count = Int(digits), digits.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
            count > 0, count <= Int.max >> shift, (count << shift) % StoreGeometry.blockByteCount == 0
        else {
            throw .badSize(text)
        }

        return count << shift
    }
}
