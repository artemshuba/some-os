// expect-error: is not concurrency-safe because it is nonisolated global shared mutable state
import SwiftOS

/// A static every instance of the domain would share.
enum Tally {
    static var count = 0
}
