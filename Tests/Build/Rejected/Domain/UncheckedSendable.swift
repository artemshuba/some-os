// expect-error: the attribute @unchecked is not allowed in a typed domain
import SwiftOS

/// A mutable class declared safe to share, which the compiler takes on trust.
final class Tally: @unchecked Sendable {
    var count = 0
}
