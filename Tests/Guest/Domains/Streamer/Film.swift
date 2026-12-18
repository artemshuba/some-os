import Store

/// What the streamer's collection holds in one revision: a film as it was shot, or the same one cut.
///
/// The revisions take turns. An odd one adds the next film, beside the last one's cut. The even one after it
/// has that film changed across the seam of two pieces, its end cut off and another put there, all under the
/// name of the last one's cut.
///
/// `Tests/Boot/check-store.py` knows the same numbers.
struct Film: Sendable {
    /// Some of the film's bytes.
    private struct Part {
        /// Where the part ends, and the next begins.
        let end: UInt64

        /// What is in it: the take's bytes from the same offset on.
        let take: Take
    }

    /// The bytes of a piece.
    private static var pieceByteCount: UInt64 { UInt64(LargeKey.maximumTransferByteCount) }

    /// The bytes of a film as it was shot: 261 pieces, the last one short.
    static var byteCount: UInt64 { 260 * pieceByteCount + 1_234 }

    /// The bytes that the cut changes, in two pieces.
    static var changed: Range<UInt64> { 100 * pieceByteCount - 1_000..<100 * pieceByteCount + 2_000 }

    /// How many of its bytes a film keeps when it is cut, and how many it then has with its other end.
    static var keptByteCount: UInt64 { 258 * pieceByteCount + 77 }
    static var cutByteCount: UInt64 { keptByteCount + 5_000 }

    /// How many takes the numbers of one film's are apart.
    private static let takesPerFilm: UInt64 = 4

    /// Which film it is, from 1 on.
    let number: UInt64

    /// Whether it is cut.
    let isCut: Bool

    /// The film as it was shot, and what the cut puts in its middle and at its end.
    var shot: Take { Take(number * Self.takesPerFilm) }
    var change: Take { Take(number * Self.takesPerFilm + 1) }
    var ending: Take { Take(number * Self.takesPerFilm + 2) }

    /// How many bytes it has.
    var byteCount: UInt64 { isCut ? Self.cutByteCount : Self.byteCount }

    /// The film that the revision `revision` adds or cuts.
    init(of revision: UInt64) {
        self.init(number: (revision + 1) / 2, isCut: revision.isMultiple(of: 2))
    }

    /// The film `number`, cut or not.
    init(number: UInt64, isCut: Bool) {
        self.number = number
        self.isCut = isCut
    }

    /// Whether `bytes` are the film's from `offset` on.
    func holds(_ bytes: Span<UInt8>, at offset: UInt64) -> Bool {
        let parts =
            isCut
            ? [
                Part(end: Self.changed.lowerBound, take: shot), Part(end: Self.changed.upperBound, take: change),
                Part(end: Self.keptByteCount, take: shot), Part(end: Self.cutByteCount, take: ending),
            ] : [Part(end: Self.byteCount, take: shot)]
        var index = 0

        for part in parts {
            while index < bytes.count, offset + UInt64(index) < part.end {
                guard bytes[index] == part.take[offset + UInt64(index)] else {
                    return false
                }

                index += 1
            }
        }

        return index == bytes.count
    }
}
